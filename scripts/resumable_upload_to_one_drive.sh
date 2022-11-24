#!/bin/bash

set -o nounset
set -o pipefail
set -o errexit

function f_cleanup {
  # Remove temporary files
  echo "INFO: removing dir: $TMP_DIR"
  rm -rf $TMP_DIR
  echo DONE
}

FILE_PATH=`realpath $1`
UPLOAD_URL=$2

# Special handling may be needed to get the right size for sparse files, etc.
FILE_SIZE=`du -b $FILE_PATH | tr '\t' ' ' | cut -d ' ' -f1`
echo "INFO: file to be uploaded: $FILE_PATH, size: $FILE_SIZE"

TMP_DIR=`mktemp -d`
echo "INFO: TMP_DIR: $TMP_DIR"
trap f_cleanup 0 1 2 3 6

cd $TMP_DIR
split $FILE_PATH -b10M -d

l=0; for f in `ls`; do
  chunk_size=`du -b $f | tr '\t' ' ' | cut -d ' ' -f1`
  ((r=l+chunk_size-1))
  echo "curl -X PUT --data-binary @$f -H 'Content-Length: $chunk_size' -H 'Content-Range: bytes $l-$r/$FILE_SIZE'"
  curl -X PUT --data-binary @$f -H "Content-Length: $chunk_size" -H "Content-Range: bytes $l-$r/$FILE_SIZE" $UPLOAD_URL
  echo
  ((l+=chunk_size))
done

# If assertion fails, likely something is wrong with this script
((r=FILE_SIZE-r-1))
if [ "$r" != "0" ]; then
  echo "FATAL: Internal error. File size vs uploaded size doesn't match up"
fi
