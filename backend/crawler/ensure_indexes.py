import os
import sys
from pymongo import ASCENDING, MongoClient

sys.path.insert(0, os.path.dirname(__file__))

from crawlers.base_crawler import MONGO_TIMEOUT_OPTIONS


def ensure_indexes(db) -> list[str]:
    """Idempotently ensures required MongoDB indexes for U-Art API & crawler safety."""
    col = db.performances
    specs = [
        ("id", [("id", ASCENDING)], {"unique": True, "name": "idx_id_unique"}),
        ("kopisId", [("kopisId", ASCENDING)], {"sparse": True, "name": "idx_kopis_id"}),
        ("aliases", [("aliases", ASCENDING)], {"sparse": True, "name": "idx_aliases"}),
        ("startDate_id", [("startDate", ASCENDING), ("id", ASCENDING)], {"name": "idx_start_date_id"}),
        ("endDate", [("endDate", ASCENDING)], {"name": "idx_end_date"}),
        ("genre", [("genre", ASCENDING)], {"name": "idx_genre"}),
        ("district", [("district", ASCENDING)], {"name": "idx_district"}),
        ("state", [("state", ASCENDING)], {"name": "idx_state"}),
    ]
    existing_by_key: dict[tuple[tuple[str, int], ...], tuple[str, dict]] = {}
    for existing_name, info in col.index_information().items():
        raw_key = info.get("key") or []
        norm_key = tuple((str(field), int(direction)) for field, direction in raw_key)
        existing_by_key[norm_key] = (existing_name, info)

    verified: list[str] = []
    created: list[str] = []
    for _label, keys, opts in specs:
        norm_key = tuple((str(field), int(direction)) for field, direction in keys)
        if norm_key in existing_by_key:
            existing_name, info = existing_by_key[norm_key]
            if opts.get("unique") and not info.get("unique"):
                print(
                    f"[INDEXES] WARNING: '{existing_name}' covers {keys} without unique=True; "
                    "skipping drop/recreate to avoid live index conflict."
                )
            verified.append(existing_name)
            continue
        name = col.create_index(keys, **opts)
        verified.append(name)
        created.append(name)
    print(
        f"[INDEXES] Verified {len(verified)} indexes on 'uart.performances' "
        f"(created={len(created)}): {', '.join(verified)}"
    )
    return verified


def main() -> int:
    mongo_uri = os.getenv("MONGO_URI", "").strip()
    if not mongo_uri:
        print("ERROR: MONGO_URI environment variable is required")
        return 1
    client = MongoClient(mongo_uri, **MONGO_TIMEOUT_OPTIONS)
    try:
        ensure_indexes(client.uart)
    finally:
        client.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
