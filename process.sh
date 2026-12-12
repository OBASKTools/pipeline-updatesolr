#!/bin/bash

set -e

echo "process started"
echo "Start: obask-pipeline-updatesolr"
echo "OBASKTIME:"
date

DATA=/data/dumps
host=${SOLR_HOST:-solr}
port=${SOLR_PORT:-8983}
collection=${SOLR_COLLECTION:-ontology}
# Delete all documents before indexing, so entities removed from the data do not linger
# in a collection kept on a persistent volume. Set to false to keep accumulating documents.
SOLR_CLEAR_BEFORE_INDEX=${SOLR_CLEAR_BEFORE_INDEX:-true}
# How long to wait for Solr to answer before giving up (seconds).
SOLR_WAIT_TIMEOUT=${SOLR_WAIT_TIMEOUT:-300}

base_url="http://$host:$port/solr/$collection"

if [ ! -f "$DATA/solr.json" ]; then echo "ERROR: No solr.json in data directory! Aborting.. " && exit 1; fi

cd $DATA

# Solr may still be starting when this container starts (compose only waits for the
# container to start, not for Solr to answer).
echo "Waiting for $collection in server $host:$port"
waited=0
until [ "$(curl -s -o /dev/null -w '%{http_code}' "$base_url/admin/ping")" = 200 ]; do
  if [ "$waited" -ge "$SOLR_WAIT_TIMEOUT" ]; then
    echo "ERROR: $base_url did not answer within ${SOLR_WAIT_TIMEOUT}s. Aborting.."
    exit 1
  fi
  sleep 5
  waited=$((waited + 5))
done

index() {
  curl --location --request POST "$base_url/update/json?commit=true" --header 'Content-Type: application/json' --data-binary '@solr.json' --show-error --fail
}

if [ "$SOLR_CLEAR_BEFORE_INDEX" = true ]; then
  # No commit here: the delete becomes visible together with the new documents when the
  # indexing request below commits, so searches never see an empty collection.
  echo "Deleting existing documents from $collection (not committed until indexing finishes)"
  curl --location --request POST "$base_url/update" --header 'Content-Type: application/json' --data-binary '{"delete":{"query":"*:*"}}' --show-error --fail
fi

echo "Indexing $collection in server $host:$port"
index

echo "Initializing schema for $collection collection in server $host:$port"
changes_file=$(mktemp)
bash /updatesolr/solr_schema_initializer.sh -h $host -p $port -c $collection -f "$changes_file"
changes=$(cat "$changes_file")
rm -f "$changes_file"

# Copy fields only apply to documents indexed after they are added, so re-index only if
# the schema changed (first run on a fresh collection). Otherwise the first pass is enough.
if [ "$changes" != 0 ]; then
  echo "Schema changed ($changes changes), re-indexing $collection in server $host:$port"
  index
else
  echo "Schema unchanged, skipping re-index"
fi

echo "End: obaskb-pipeline-updatesolr"
echo "OBASKTIME:"
date
echo "process complete"
