import argparse
import os
import sys
from datetime import datetime, timezone
from pymongo import MongoClient

# Add crawlers package to path
sys.path.insert(0, os.path.dirname(__file__))

from crawlers.base_crawler import (
    DETAIL_TEXT_FIELDS,
    MONGO_TIMEOUT_OPTIONS,
    _clean_text,
    canonical_date,
    canonical_title,
    is_same_performance,
    map_venue_to_district,
    merge_booking_links,
    normalize_media_url,
    normalize_venue_name,
    today_kst_str,
)

MAX_BACKUPS_TO_KEEP = 5
BACKUP_PREFIX = "performances_backup_"


def _prune_old_backups(db, keep: int = MAX_BACKUPS_TO_KEEP) -> int:
    backups = sorted(
        name for name in db.list_collection_names() if name.startswith(BACKUP_PREFIX)
    )
    to_drop = backups if keep <= 0 else (backups[:-keep] if len(backups) > keep else [])
    for name in to_drop:
        db.drop_collection(name)
    return len(to_drop)


def run_deduplication(dry_run: bool = False, uri: str | None = None):
    mongo_uri = (uri or os.getenv("MONGO_URI", "")).strip()
    if not mongo_uri:
        raise RuntimeError("MONGO_URI environment variable or --uri is required")

    print("Connecting to MongoDB...")
    client = MongoClient(mongo_uri, **MONGO_TIMEOUT_OPTIONS)
    try:
        db = client.uart
        performances = db.performances

        all_docs = list(performances.find({}))
        # Deterministic ordering so clustering is reproducible
        all_docs.sort(
            key=lambda d: (
                0 if d.get("source") == "KOPIS" else 1,
                canonical_date(d.get("startDate", "")),
                str(d.get("id") or ""),
            )
        )
        total_before = len(all_docs)
        print(f"[*] Total documents found in 'performances': {total_before}")

        if total_before == 0:
            print("[!] No documents to deduplicate. Exiting.")
            return

        # 1. Cluster duplicates
        clusters = []
        processed_ids = set()

        for i, doc in enumerate(all_docs):
            doc_id = doc["_id"]
            if doc_id in processed_ids:
                continue

            cluster = [doc]
            processed_ids.add(doc_id)

            for other_doc in all_docs[i + 1 :]:
                other_id = other_doc["_id"]
                if other_id in processed_ids:
                    continue

                if is_same_performance(doc, other_doc):
                    cluster.append(other_doc)
                    processed_ids.add(other_id)

            clusters.append(cluster)

        duplicate_groups = [c for c in clusters if len(c) > 1]
        print(
            f"[*] Found {len(duplicate_groups)} duplicate clusters across {total_before} documents."
        )

        # 2. Backup only before mutating/deleting duplicates, and always prune old backups
        backup_col_name = None
        if not dry_run:
            if duplicate_groups:
                stamp = datetime.now(timezone.utc).strftime("%Y%m%d_%H%M%S_%f")
                backup_col_name = f"{BACKUP_PREFIX}{stamp}"
                print(f"[*] Creating backup collection: '{backup_col_name}'...")
                db[backup_col_name].insert_many(all_docs)
                print(f"[+] Backup created with {len(all_docs)} documents.")
            dropped = _prune_old_backups(db, keep=MAX_BACKUPS_TO_KEEP)
            if dropped:
                print(f"[+] Pruned {dropped} old backup collections (keeping latest {MAX_BACKUPS_TO_KEEP}).")

        removed_ids = []
        now_utc = datetime.now(timezone.utc)

        for group in duplicate_groups:
            kopis_docs = [d for d in group if d.get("source") == "KOPIS"]
            if kopis_docs:
                master = kopis_docs[0]
                others = [d for d in group if d["_id"] != master["_id"]]
            else:
                master = group[0]
                others = group[1:]

            master_links = master.get("bookingLinks") or []
            for other in others:
                master_links = merge_booking_links(other.get("bookingLinks") or [], master_links)

            update_fields: dict = {
                "bookingLinks": master_links,
                "startDate": canonical_date(master.get("startDate", "")) or master.get("startDate", ""),
                "normTitle": canonical_title(master.get("title", "")),
                "updatedAt": now_utc,
            }
            alias_ids: set[str] = {
                a
                for a in (master.get("aliases") or [])
                if isinstance(a, str) and a and a != master.get("id")
            }
            for other in others:
                for a in other.get("aliases") or []:
                    if isinstance(a, str) and a and a != master.get("id"):
                        alias_ids.add(a)
                other_id = other.get("id")
                if isinstance(other_id, str) and other_id and other_id != master.get("id"):
                    alias_ids.add(other_id)
            if alias_ids:
                update_fields["aliases"] = sorted(alias_ids)
            if master.get("endDate"):
                update_fields["endDate"] = canonical_date(master.get("endDate", "")) or master.get("endDate", "")

            for field in DETAIL_TEXT_FIELDS:
                if not _clean_text(master.get(field)):
                    for other in others:
                        other_val = _clean_text(other.get(field))
                        if other_val:
                            update_fields[field] = (
                                normalize_media_url(other_val)
                                if field == "posterUrl"
                                else other_val
                            )
                            break

            if master.get("detailImages"):
                update_fields["detailImages"] = [
                    norm
                    for u in master.get("detailImages") or []
                    if (norm := normalize_media_url(u))
                ]
            else:
                for other in others:
                    imgs = [
                        norm
                        for u in other.get("detailImages") or []
                        if (norm := normalize_media_url(u))
                    ]
                    if imgs:
                        update_fields["detailImages"] = imgs
                        break

            if master.get("posterUrl"):
                norm_poster = normalize_media_url(master["posterUrl"])
                if norm_poster:
                    update_fields["posterUrl"] = norm_poster
                else:
                    for other in others:
                        alt = normalize_media_url(other.get("posterUrl") or "")
                        if alt:
                            update_fields["posterUrl"] = alt
                            break

            if "(" not in (master.get("venue") or ""):
                for other in others:
                    if "(" in (other.get("venue") or ""):
                        update_fields["venue"] = normalize_venue_name(other["venue"])
                        break

            print(
                f"  -> Merging {len(group)} docs into: '{master.get('title')}' (date: {master.get('startDate')})"
            )
            for other in others:
                print(
                    f"     - Removing duplicate: '{other.get('title')}' (id: {other.get('id')}, source: {other.get('source')})"
                )
                removed_ids.append(other["_id"])

            if not dry_run:
                performances.update_one(
                    {"_id": master["_id"]},
                    {"$set": update_fields, "$unset": {"isSoldOut": ""}},
                )

        if not dry_run:
            if removed_ids:
                delete_result = performances.delete_many({"_id": {"$in": removed_ids}})
                print(
                    f"[+] Successfully deleted {delete_result.deleted_count}/{len(removed_ids)} duplicate documents."
                )

            unset_result = performances.update_many(
                {"isSoldOut": {"$exists": True}},
                {"$unset": {"isSoldOut": ""}},
            )
            if unset_result.modified_count:
                print(
                    f"[+] Removed deprecated 'isSoldOut' from {unset_result.modified_count} documents."
                )

            # Normalize standalone dates/venues/districts/links BEFORE state transitions
            norm_count = 0
            for doc in performances.find({}):
                updates: dict = {}
                old_start = doc.get("startDate") or ""
                new_start = canonical_date(old_start) if old_start else ""
                if new_start and new_start != old_start:
                    updates["startDate"] = new_start
                old_end = doc.get("endDate") or ""
                new_end = canonical_date(old_end) if old_end else ""
                if new_end and new_end != old_end:
                    updates["endDate"] = new_end
                old_venue = doc.get("venue") or ""
                new_venue = normalize_venue_name(old_venue)
                if new_venue and new_venue != old_venue:
                    updates["venue"] = new_venue
                target_venue = new_venue or old_venue
                if not _clean_text(doc.get("district")) or doc.get("district") not in (
                    "중구",
                    "남구",
                    "북구",
                    "동구",
                    "울주군",
                ):
                    mapped_district = map_venue_to_district(target_venue)
                    if mapped_district != "전체":
                        updates["district"] = mapped_district
                old_poster = doc.get("posterUrl") or ""
                if old_poster:
                    new_poster = normalize_media_url(old_poster)
                    if new_poster != old_poster:
                        updates["posterUrl"] = new_poster
                if isinstance(doc.get("detailImages"), list):
                    old_imgs = doc["detailImages"]
                    new_imgs = [norm for u in old_imgs if (norm := normalize_media_url(u))]
                    if new_imgs != old_imgs:
                        updates["detailImages"] = new_imgs
                for tf in ("price", "cast", "runtime", "timeGuidance", "ageLimit"):
                    if doc.get(tf) in ("None", "null"):
                        updates[tf] = ""
                old_links = doc.get("bookingLinks")
                new_links = merge_booking_links(old_links or [], [])
                if new_links != (old_links if isinstance(old_links, list) else None):
                    updates["bookingLinks"] = new_links
                if doc.get("title"):
                    new_norm_title = canonical_title(doc["title"])
                    if new_norm_title and new_norm_title != doc.get("normTitle"):
                        updates["normTitle"] = new_norm_title
                if updates:
                    updates["updatedAt"] = now_utc
                    performances.update_one({"_id": doc["_id"]}, {"$set": updates})
                    norm_count += 1
            if norm_count:
                print(f"[+] Normalized dates/venue/district/media/links on {norm_count} documents.")

            # Use KST business date for state transitions (avoids 00:00-08:59 KST lag)
            today_str = today_kst_str()
            ended_result = performances.update_many(
                {
                    "endDate": {"$lt": today_str, "$ne": ""},
                    "state": {"$nin": ["공연완료", "공연취소"]},
                },
                {"$set": {"state": "공연완료", "updatedAt": now_utc}},
            )
            if ended_result.modified_count:
                print(
                    f"[+] Marked {ended_result.modified_count} ended performances as '공연완료' (KST {today_str})."
                )

            started_result = performances.update_many(
                {
                    "startDate": {"$lte": today_str, "$ne": ""},
                    "endDate": {"$gte": today_str},
                    "state": "공연예정",
                },
                {"$set": {"state": "공연중", "updatedAt": now_utc}},
            )
            if started_result.modified_count:
                print(
                    f"[+] Promoted {started_result.modified_count} started performances to '공연중' (KST {today_str})."
                )

        total_after = total_before - len(removed_ids) if not dry_run else total_before
        print("\n" + "=" * 50)
        print("DEDUPLICATION SUMMARY REPORT")
        print("=" * 50)
        print(f"Total documents before: {total_before}")
        print(f"Duplicate clusters resolved: {len(duplicate_groups)}")
        print(f"Redundant documents removed: {len(removed_ids)}")
        print(f"Total clean documents after: {total_after}")
        if not dry_run and backup_col_name:
            print(f"Backup preserved in: '{backup_col_name}'")
        elif dry_run:
            print("[DRY-RUN completed. No changes made to DB]")
        print("=" * 50 + "\n")
    finally:
        client.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="U-Art Database Deduplication Tool")
    parser.add_argument(
        "--dry-run", action="store_true", help="Simulate without modifying database"
    )
    parser.add_argument("--uri", type=str, default=None, help="Custom MongoDB URI")
    args = parser.parse_args()

    run_deduplication(dry_run=args.dry_run, uri=args.uri)
