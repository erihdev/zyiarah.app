#!/usr/bin/env python3
"""يرفع بطاقة بيانات المتجر (النصوص والصور) إلى Google Play عبر Edits API.

المصدر: `store/play/<lang>/` للنصوص، و`assets/` للصور. لا يرفع حزماً ولا يمسّ
المسارات؛ يُنشئ edit واحداً ويُثبّته. يُستدعى من `play_listing_sync.yml`.
"""
import os
import sys
from pathlib import Path

from google.oauth2 import service_account
from googleapiclient.discovery import build
from googleapiclient.errors import HttpError
from googleapiclient.http import MediaFileUpload

ROOT = Path(__file__).resolve().parent.parent
PACKAGE = os.environ.get("PLAY_PACKAGE_NAME", "com.zyiarah.app")
LANG = os.environ.get("PLAY_LISTING_LANG", "ar")
KEY_FILE = os.environ["PLAY_SERVICE_ACCOUNT_FILE"]

IMAGES = {
    "icon": [ROOT / "assets/play_store_icon_512.png"],
    "featureGraphic": [ROOT / "assets/play_store_feature_graphic.png"],
    "phoneScreenshots": sorted((ROOT / "assets/play_store_screenshots").glob("*.png")),
}


def read_text(name: str) -> str:
    return (ROOT / "store/play" / LANG / name).read_text(encoding="utf-8").strip()


def main() -> int:
    creds = service_account.Credentials.from_service_account_file(
        KEY_FILE, scopes=["https://www.googleapis.com/auth/androidpublisher"]
    )
    svc = build("androidpublisher", "v3", credentials=creds, cache_discovery=False)
    edits = svc.edits()
    edit_id = edits.insert(packageName=PACKAGE, body={}).execute()["id"]
    print(f"edit {edit_id} for {PACKAGE}")

    listing = {
        "language": LANG,
        "title": read_text("title.txt"),
        "shortDescription": read_text("short_description.txt"),
        "fullDescription": read_text("full_description.txt"),
    }
    for k in ("title", "shortDescription", "fullDescription"):
        print(f"{k}: {len(listing[k])} chars")
    edits.listings().update(
        packageName=PACKAGE, editId=edit_id, language=LANG, body=listing
    ).execute()

    for image_type, files in IMAGES.items():
        missing = [str(f) for f in files if not f.is_file()]
        if missing or not files:
            print(f"::error::صور {image_type} غير موجودة: {missing or 'لا ملفات'}")
            return 1
        edits.images().deleteall(
            packageName=PACKAGE, editId=edit_id, language=LANG, imageType=image_type
        ).execute()
        for f in files:
            media = MediaFileUpload(str(f), mimetype="image/png", resumable=False)
            res = edits.images().upload(
                packageName=PACKAGE,
                editId=edit_id,
                language=LANG,
                imageType=image_type,
                media_body=media,
            ).execute()
            print(f"{image_type}: {f.name} -> {res.get('image', {}).get('id', '?')}")

    # تفاصيل الاتصال تُحدَّث اختيارياً فقط: PLAY_SKIP_DETAILS=true يُبقيها كما هي في
    # Console، ويحصر الـ edit في النصوص والصور (يُفيد عند تشخيص 403 عند التثبيت).
    skip_details = os.environ.get("PLAY_SKIP_DETAILS", "").lower() == "true"
    contact_email = os.environ.get("PLAY_CONTACT_EMAIL", "")
    contact_website = os.environ.get("PLAY_CONTACT_WEBSITE", "")
    if skip_details:
        print("details: skipped (PLAY_SKIP_DETAILS)")
    elif contact_email or contact_website:
        details = edits.details().get(packageName=PACKAGE, editId=edit_id).execute()
        details["defaultLanguage"] = details.get("defaultLanguage") or LANG
        if contact_email:
            details["contactEmail"] = contact_email
        if contact_website:
            details["contactWebsite"] = contact_website
        edits.details().update(packageName=PACKAGE, editId=edit_id, body=details).execute()
        print(f"details: {details}")

    try:
        edits.commit(packageName=PACKAGE, editId=edit_id).execute()
    except HttpError as e:
        if e.resp.status == 400 and b"changesNotSentForReview" in (e.content or b""):
            edits.commit(
                packageName=PACKAGE, editId=edit_id, changesNotSentForReview=True
            ).execute()
        elif e.resp.status == 403:
            # التثبيت هو حيث تُفرَض أذونات حساب الخدمة؛ الرفع إلى الـ edit نفسه ينجح
            # بلا إذن. تعديل بطاقة المتجر يحتاج «إدارة التوفُّر في المتجر» على التطبيق
            # في «المستخدمون والأذونات»، وقد يتأخر سريان إذن جديد.
            print(
                "::error::رفض Google Play تثبيت التعديل (403). تأكّد أن حساب الخدمة"
                " يملك إذن «إدارة التوفُّر في المتجر» على هذا التطبيق، أو أعد"
                " التشغيل بعد قليل إن أُضيف الإذن للتوّ."
            )
            raise
        else:
            raise
    print("committed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
