#!/usr/bin/env bash
#
# This script updates ontology schema with ngram based new search fields. These new text fields has naming: *_autosuggest_e,
# *_autosuggest_se, *_autosuggest_ne and *_autosuggest_ts, and enable partial matching capability. To run this script, 
# your solr should be up and running and the latest dump file, solr.json, is uploaded.
#
# Important: After the schema change, reindexing is required. For this purpose, you can simply re-upload the dump data
# to the ontology collection.
#
# Usage:
# bash solr_schema_initializer.sh -h localhost -p 8993 -c ontology [-f changes_file]
#
# Existing field types, fields and copy fields are skipped, so the script can be re-run safely.
# With -f, the number of schema changes made is written to that file.

set -e

autocomplete_single_val_fields=(label)
autocomplete_multi_val_fields=(synonym_hasExactSynonym synonym_hasNarrowSynonym synonym_hasBroadSynonym)

autocomplete_fields=("${autocomplete_single_val_fields[@]}" "${autocomplete_multi_val_fields[@]}")

changes_file=""

while getopts h:p:c:f: flag
do
    case "${flag}" in
        h) host=${OPTARG};;
        p) port=${OPTARG};;
        c) collection=${OPTARG};;
        f) changes_file=${OPTARG};;
        *) echo "!!! Invalid flag. Supported flags: -h host, -p port, -c collection, -f changes file."
    esac
done

echo "Updating $collection in server $host:$port"

schema_url="http://$host:$port/solr/$collection/schema"
changes=0

# The Schema API rejects adding a field type, field or copy field that already exists
# (HTTP 400), so every add below first checks whether the item is there and skips it if so.
# This makes the script safe to run against a collection whose schema survived from an
# earlier run (e.g. a persistent Solr volume).

# http_status URL: prints the HTTP status of a GET (000 if Solr cannot be reached).
http_status() {
  curl -s -o /dev/null -w '%{http_code}' "$1"
}

# exists KIND NAME: KIND is fieldtypes or fields. Returns 0 if present, 1 if absent.
exists() {
  local status
  status=$(http_status "$schema_url/$1/$2")
  case "$status" in
    200) return 0 ;;
    404) return 1 ;;
    *) echo "ERROR: unexpected HTTP status $status for $schema_url/$1/$2" >&2; exit 1 ;;
  esac
}

# copy_field_exists SOURCE DEST
copy_field_exists() {
  curl -s --show-error --fail "$schema_url/copyfields?source.fl=$1&dest.fl=$2" \
    | tr -d ' \n' | grep -q "\"dest\":\"$2\""
}

# schema_post JSON: send one Schema API command.
schema_post() {
  curl -X POST -H 'Content-type:application/json' --data-binary "$1" "$schema_url" --show-error --fail
  changes=$((changes + 1))
}

# add_field_type NAME JSON
add_field_type() {
  if exists fieldtypes "$1"; then
    echo "Field type $1 already exists, skipping"
  else
    schema_post "$2"
  fi
}

# add_field NAME JSON
add_field() {
  if exists fields "$1"; then
    echo "Field $1 already exists, skipping"
  else
    schema_post "$2"
  fi
}

# add_copy_field SOURCE DEST
add_copy_field() {
  if copy_field_exists "$1" "$2"; then
    echo "Copy field $1 -> $2 already exists, skipping"
  else
    schema_post "{
    \"add-copy-field\":{
    \"source\":\"$1\",
    \"dest\":\"$2\"}
  }"
  fi
}

echo "Adding texEdge field type"
add_field_type textEdge "{
  \"add-field-type\":{
    \"name\":\"textEdge\",
    \"class\":\"solr.TextField\",
    \"indexAnalyzer\":{
      \"tokenizer\":{
         \"class\":\"solr.StandardTokenizerFactory\" },
       \"filters\":[{\"class\":\"solr.WordDelimiterGraphFilterFactory\",
                     \"splitOnCaseChange\":\"0\"},
                    {\"class\":\"solr.LowerCaseFilterFactory\"},
                    {\"class\":\"solr.EdgeNGramFilterFactory\",
                     \"minGramSize\":\"2\",
                     \"maxGramSize\":\"35\"}]
    },
    \"queryAnalyzer\":{
      \"tokenizer\":{
         \"class\":\"solr.WhitespaceTokenizerFactory\" },
       \"filters\":[{\"class\":\"solr.WordDelimiterGraphFilterFactory\",
                     \"splitOnCaseChange\":\"0\"},
		    {\"class\":\"solr.EnglishMinimalStemFilterFactory\"},
                    {\"class\":\"solr.LowerCaseFilterFactory\"}]
    }
  }
}"

echo "Adding textShingleEdge field type"
add_field_type textShingleEdge "{
  \"add-field-type\":{
    \"name\":\"textShingleEdge\",
    \"class\":\"solr.TextField\",
    \"indexAnalyzer\":{
      \"tokenizer\":{
         \"class\":\"solr.StandardTokenizerFactory\" },
       \"filters\":[{\"class\":\"solr.ShingleFilterFactory\",
                     \"maxShingleSize\":\"4\",
                     \"outputUnigrams\":\"false\"},
                   {\"class\":\"solr.LowerCaseFilterFactory\" },
                   {\"class\":\"solr.RemoveDuplicatesTokenFilterFactory\"}]
    },
    \"queryAnalyzer\":{
      \"tokenizer\":{
         \"class\":\"solr.KeywordTokenizerFactory\" },
       \"filters\":[{\"class\":\"solr.LowerCaseFilterFactory\" },
                   {\"class\":\"solr.RemoveDuplicatesTokenFilterFactory\"}]
    }
  }
}"

echo "Adding nameExact field type"
add_field_type nameExact "{
  \"add-field-type\":{
    \"name\":\"nameExact\",
    \"class\":\"solr.TextField\",
    \"indexAnalyzer\":{
      \"tokenizer\":{
         \"class\":\"solr.KeywordTokenizerFactory\"},
       \"filters\":[{\"class\":\"solr.LowerCaseFilterFactory\" },
                   {\"class\":\"solr.RemoveDuplicatesTokenFilterFactory\"}]
    },
    \"queryAnalyzer\":{
      \"tokenizer\":{
         \"class\":\"solr.KeywordTokenizerFactory\" },
       \"filters\":[{\"class\":\"solr.LowerCaseFilterFactory\"},
                   {\"class\":\"solr.RemoveDuplicatesTokenFilterFactory\" }]
    }
  }  
}"

echo "Adding textStart field type"
add_field_type textStart "{
  \"add-field-type\":{
    \"name\":\"textStart\",
    \"class\":\"solr.TextField\",
    \"indexAnalyzer\":{
      \"tokenizer\":{
         \"class\":\"solr.KeywordTokenizerFactory\"},
       \"filters\":[{\"class\":\"solr.LowerCaseFilterFactory\" },
                   {\"class\":\"solr.RemoveDuplicatesTokenFilterFactory\"},
                   {\"class\":\"solr.EdgeNGramFilterFactory\",
                   \"minGramSize\":\"3\",
                   \"maxGramSize\":\"35\"}]
    },
    \"queryAnalyzer\":{
      \"tokenizer\":{
         \"class\":\"solr.KeywordTokenizerFactory\" },
       \"filters\":[{\"class\":\"solr.LowerCaseFilterFactory\"},
                   {\"class\":\"solr.RemoveDuplicatesTokenFilterFactory\"}]
    }
  }
}"

echo "Adding auto complete single value fields: ${autocomplete_single_val_fields[*]}"
for field in "${autocomplete_single_val_fields[@]}"; do

  echo "Adding auto complete field e: ${field}"
  add_field "${field}_autosuggest_e" "{
    \"add-field\":{
       \"name\":\"${field}_autosuggest_e\",
       \"type\":\"textEdge\",
       \"indexed\":true,
       \"stored\":true,
       \"multiValued\":false
     }
  }"

  echo "Adding auto complete field se: ${field}"
  add_field "${field}_autosuggest_se" "{
    \"add-field\":{
       \"name\":\"${field}_autosuggest_se\",
       \"type\":\"textShingleEdge\",
       \"indexed\":true,
       \"stored\":true,
       \"multiValued\":false
     }
  }"

  echo "Adding auto complete field ne: ${field}"
  add_field "${field}_autosuggest_ne" "{
    \"add-field\":{
       \"name\":\"${field}_autosuggest_ne\",
       \"type\":\"nameExact\",
       \"indexed\":true,
       \"stored\":true,
       \"multiValued\":false
     }
  }"

  echo "Adding auto complete field ts: ${field}"
  add_field "${field}_autosuggest_ts" "{
    \"add-field\":{
       \"name\":\"${field}_autosuggest_ts\",
       \"type\":\"textStart\",
       \"indexed\":true,
       \"stored\":true,
       \"multiValued\":false,
       \"omitNorms\":false
     }
  }"

done

echo "Adding auto complete multi value fields: ${autocomplete_multi_val_fields[*]}"
for field in "${autocomplete_multi_val_fields[@]}"; do

  echo "Adding auto complete field e: ${field}"
  add_field "${field}_autosuggest_e" "{
    \"add-field\":{
       \"name\":\"${field}_autosuggest_e\",
       \"type\":\"textEdge\",
       \"indexed\":true,
       \"stored\":true,
       \"multiValued\":true
     }
  }"

  echo "Adding auto complete field se: ${field}"
  add_field "${field}_autosuggest_se" "{
    \"add-field\":{
       \"name\":\"${field}_autosuggest_se\",
       \"type\":\"textShingleEdge\",
       \"indexed\":true,
       \"stored\":true,
       \"multiValued\":true
     }
  }"

  echo "Adding auto complete field ne: ${field}"
  add_field "${field}_autosuggest_ne" "{
    \"add-field\":{
       \"name\":\"${field}_autosuggest_ne\",
       \"type\":\"nameExact\",
       \"indexed\":true,
       \"stored\":true,
       \"multiValued\":true
     }
  }"

  echo "Adding auto complete field ts: ${field}"
  add_field "${field}_autosuggest_ts" "{
    \"add-field\":{
       \"name\":\"${field}_autosuggest_ts\",
       \"type\":\"textStart\",
       \"indexed\":true,
       \"stored\":true,
       \"multiValued\":true,
       \"omitNorms\":false
     }
  }"

done

echo "Copying auto complete fields: ${autocomplete_fields[*]}"
for field in "${autocomplete_fields[@]}"; do

  echo "Copying auto complete field e: ${field}"
  add_copy_field "${field}" "${field}_autosuggest_e"

  echo "Copying auto complete field se: ${field}"
  add_copy_field "${field}" "${field}_autosuggest_se"

  echo "Copying auto complete field ne: ${field}"
  add_copy_field "${field}" "${field}_autosuggest_ne"

  echo "Copying auto complete field ts: ${field}"
  add_copy_field "${field}" "${field}_autosuggest_ts"

done

if [ -n "$changes_file" ]; then
  echo "$changes" > "$changes_file"
fi

echo "Schema changes made: $changes"
echo "successfully finished configuring solr schema with the Schema API."
echo "SUCCESS"
