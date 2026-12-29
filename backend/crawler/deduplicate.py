import argparse
import os
import sys
from datetime import datetime, timezone
from pymongo import MongoClient

# Add crawlers package to path
sys.path.insert(0, os.path.dirname(__file__))

from crawlers.base_crawler import (
    DETAIL_TEXT_FIELDS,
    canonical_date,
    canonical_title,
    is_same_performance,
    map_venue_to_district,
    merge_booking_links,
    normalize_booking_url,
    normalize_media_url,
    normalize_venue_name,
)


def run_deduplication(dry_run: bool = False, uri: str | None = None):
    mongo_uri = (uri or os.getenv("MONGO_URI", "")).strip()
    if not mongo_uri:
        raise RuntimeError("MONGO_URI environment variable or --uri is required")

    print("Connecting to MongoDB...")
    client = MongoClient(mongo_uri)
    try:
        db = client.uart
        performances = db.performances

        all_docs = list(performances.find({}))
        total_before = len(all_docs)
        print(f"[*] Total documents found in 'performances': {total_before}")

        if total_before == 0:
            print("[!] No documents to deduplicate. Exiting.")
            return

        # 1. Create a safe backup collection
        backup_col_name = (
            f"performances_backup_{datetime.now(timezone.utc).strftime('%Y%m%d_%H%M%S')}"
        )
        if not dry_run:
            print(f"[*] Creating backup collection: '{backup_col_name}'...")
            db[backup_col_name].insert_many(all_docs)
            print(f"[+] Backup created with {len(all_docs)} documents.")
        else:
            print(f"[DRY-RUN] Would create backup collection '{backup_col_name}'.")

        # 2. Cluster duplicates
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

        # 3. Process duplicate clusters
        duplicate_groups = [c for c in clusters if len(c) > 1]
        print(
            f"[*] Found {len(duplicate_groups)} duplicate clusters across {total_before} documents."
        )

        removed_ids = []

        for group in duplicate_groups:
            kopis_docs = [d for d in group if d.get("source") == "KOPIS"]
            if kopis_docs:
                master = kopis_docs[0]
                others = [d for d in group if d["_id"] != master["_id"]]
            else:
                master = group[0]
                others = group[1:]

            master_links = master.get("bookingLinks", [])
            for other in others:
                master_links = merge_booking_links(
                    other.get("bookingLinks", []), master_links
                )

            update_fields: dict = {
                "bookingLinks": master_links,
                "startDate": canonical_date(master.get("startDate", "")),
                "normTitle": canonical_title(master.get("title", "")),
                "updatedAt": datetime.now(timezone.utc),
            }
            if master.get("endDate"):
                update_fields["endDate"] = canonical_date(master.get("endDate", ""))

            for field in DETAIL_TEXT_FIELDS:
                if not master.get(field):
                    for other in others:
                        if other.get(field):
                            value = other.get(field)
                            update_fields[field] = (
                                normalize_media_url(value)
                                if field == "posterUrl"
                                else value
                            )
                            break

            if not master.get("detailImages"):
                for other in others:
                    if other.get("detailImages"):
                        update_fields["detailImages"] = [
                            normalize_media_url(u)
                            for u in other.get("detailImages", [])
                            if u
                        ]
                        break

            if master.get("posterUrl"):
                update_fields["posterUrl"] = normalize_media_url(master["posterUrl"])

            if "(" not in (master.get("venue") or ""):
                for other in others:
                    if "(" in (other.get("venue") or ""):
                        update_fields["venue"] = other.get("venue")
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
                    f"[+] Successfully deleted {delete_result.deleted_count} duplicate documents."
                )
            # Clean legacy isSoldOut field across all remaining documents
            unset_result = performances.update_many(
                {"isSoldOut": {"$exists": True}},
                {"$unset": {"isSoldOut": ""}},
            )
            if unset_result.modified_count:
                print(
                    f"[+] Removed deprecated 'isSoldOut' from {unset_result.modified_count} documents."
                )

            # Mark ended performances cleanly as '공연완료' and normalize venue/district/https links
            today_str = datetime.now(timezone.utc).strftime("%Y.%m.%d")
            ended_result = performances.update_many(
                {
                    "endDate": {"$lt": today_str, "$ne": ""},
                    "state": {"$in": ["공연중", "공연예정", "매진"]},
                },
                {"$set": {"state": "공연완료"}},
            )
            if ended_result.modified_count:
                print(
                    f"[+] Marked {ended_result.modified_count} ended performances as '공연완료'."
                )

            norm_count = 0
            for doc in performances.find({}):
                updates: dict = {}
                old_venue = doc.get("venue") or ""
                new_venue = normalize_venue_name(old_venue)
                if new_venue and new_venue != old_venue:
                    updates["venue"] = new_venue
                target_venue = new_venue or old_venue
                if not doc.get("district") or doc.get("district") == "전체":
                    mapped_district = map_venue_to_district(target_venue)
                    if mapped_district != "전체":
                        updates["district"] = mapped_district
                old_links = doc.get("bookingLinks") or []
                new_links = [
                    {
                        **link,
                        "url": normalize_booking_url(link.get("url") or ""),
                    }
                    for link in old_links
                    if (link.get("url") or "").strip()
                ]
                if new_links != old_links:
                    updates["bookingLinks"] = new_links
                if updates:
                    performances.update_one({"_id": doc["_id"]}, {"$set": updates})
                    norm_count += 1
            if norm_count:
                print(f"[+] Normalized venue/district/links on {norm_count} documents.")

        total_after = total_before - len(removed_ids) if not dry_run else total_before
        print("\n" + "=" * 50)
        print("DEDUPLICATION SUMMARY REPORT")
        print("=" * 50)
        print(f"Total documents before: {total_before}")
        print(f"Duplicate clusters resolved: {len(duplicate_groups)}")
        print(f"Redundant documents removed: {len(removed_ids)}")
        print(f"Total clean documents after: {total_after}")
        if not dry_run:
            print(f"Backup preserved in: '{backup_col_name}'")
        else:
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
