# Qdrant Snapshot Migration

Move collections between Qdrant Hybrid Cloud clusters via native `.snapshot`
files, staged through S3. Three steps, three scripts:

1. **Generate** a snapshot of one or more collections on the source cluster.
2. **Export** it (download + upload) to S3 as-is.
3. **Restore** it into a new/target cluster by handing Qdrant a presigned S3 URL — the target node pulls the file directly from S3, so bulk data never routes through your client machine on the restore side.

## Prerequisites

Run these on a machine or pod with network access to both Qdrant clusters and S3:

- `curl`, `jq`
- AWS CLI v2, configured with credentials that can read/write the target bucket
  (env vars, `~/.aws/credentials` profile, or an attached IAM role)
- Network/firewall access from that machine to `QDRANT_URL` / `TARGET_QDRANT_URL`
- The **target Qdrant cluster** must itself be able to reach the presigned S3 URL over HTTPS (it fetches the snapshot directly)

## Setup

```bash
cp .env.example .env
# fill in QDRANT_URL / QDRANT_API_KEY / TARGET_QDRANT_URL / TARGET_QDRANT_API_KEY / S3_BUCKET ...
set -a; source .env; set +a
chmod +x scripts/*.sh
```

## 1. Generate a snapshot

```bash
./scripts/generate_snapshot.sh -c my_collection
./scripts/generate_snapshot.sh -c coll_a -c coll_b   # multiple
./scripts/generate_snapshot.sh -a                    # every collection
```

Prints `<collection> <snapshot_name>` per line. This step is optional on its
own — `export_to_s3.sh --create` does it inline — but useful if you want to
inspect the snapshot before exporting it.

## 2. Export to S3

```bash
# export a specific existing snapshot
./scripts/export_to_s3.sh -c my_collection:my_collection-2026-07-09-12-00-00.snapshot

# take a fresh snapshot and export it in one step
./scripts/export_to_s3.sh -c my_collection --create

# snapshot + export every collection
./scripts/export_to_s3.sh -a --create
```

Downloads each snapshot to a local scratch dir, uploads it to
`s3://$S3_BUCKET/$S3_PREFIX/<collection>/<snapshot_name>`, deletes the local
copy, and writes a `manifest.json` (collection → s3 URI) you can feed
straight into the restore step. Needs enough local disk to hold the largest
single collection's snapshot at a time.

## 3. Restore into the new cluster

```bash
# restore everything exported in step 2
./scripts/restore_from_s3.sh --manifest /path/to/manifest.json

# or restore one collection explicitly
./scripts/restore_from_s3.sh -c my_collection -u s3://my-bucket/qdrant-snapshots/my_collection/my_collection-....snapshot
```

Qdrant creates the collection on the target cluster from the snapshot
contents if it doesn't already exist. The recovery call returns once the
target node has accepted the request; large collections continue recovering
in the background — check the collection's status on the target cluster
(`GET /collections/<name>`) before relying on it.

## Notes / gotchas

- `api-key` header auth is used throughout, which is what Hybrid Cloud expects; if a cluster has no API key set, leave the corresponding `*_API_KEY` var empty.
- Presigned URLs default to a 1 hour expiry (`PRESIGN_EXPIRY`); bump it for very large snapshots on slow links.
- None of these scripts delete snapshots on the source cluster — clean those up separately via `DELETE /collections/<name>/snapshots/<snapshot_name>` if storage is a concern.
- `.env` holds API keys — keep it out of version control.
