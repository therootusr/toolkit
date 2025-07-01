#!/bin/bash

# --- Configuration ---
TARGET_DIR="/ebs-io1-1tib"  # IMPORTANT: Change this to your disk's mount point
TOTAL_SIZE_GIB=1024            # Total size to fill in GiB (1 TiB = 1024 GiB)
AVG_FILE_SIZE_GIB=1            # The average file size you want
NUM_PARALLEL_JOBS=8            # Number of files to create at once. Adjust based on your CPU cores and disk speed. 4-8 is a good start.

# --- Calculations ---
AVG_FILE_SIZE_MB=$((AVG_FILE_SIZE_GIB * 1024))
START_IDX=1
END_IDX=950
NUM_FILES=$((END_IDX - START_IDX + 1))

echo "Target Directory: ${TARGET_DIR}"
echo "Total size to generate: ${TOTAL_SIZE_GIB} GiB"
echo "Average file size: ${AVG_FILE_SIZE_GIB} GiB"
echo "Number of files to create: ${NUM_FILES}"
echo "Parallel jobs: ${NUM_PARALLEL_JOBS}"
echo "---"

# Create the target directory if it doesn't exist
mkdir -p "${TARGET_DIR}"

# --- Main Logic ---
# Generate a list of file creation commands and pipe them to xargs for parallel execution.
# We will create files with sizes varying from 50% to 150% of the average size
# to make it more realistic.

seq $START_IDX $END_IDX | xargs -I{} -P ${NUM_PARALLEL_JOBS} bash -c '
    # Get the file number from the input
    file_num=$1
    target_dir=$2
    avg_size_mb=$3

    # Calculate a random size for this file (+/- 50% of the average)
    # This creates a more realistic distribution than having all files be exactly the same size.
    # The formula generates a random number between avg/2 and 3*avg/2.
    variation=$((RANDOM % avg_size_mb)) # Random number from 0 to avg_size_mb-1
    file_size_mb=$(( (avg_size_mb / 2) + variation ))

    # Define the output file path
    output_file="${target_dir}/random_file_${file_num}.dat"

    echo "Creating file ${file_num}/${NUM_FILES}: ${output_file} (${file_size_mb} MiB)"

    # Use dd to create the file with random data
    # bs=1M is a good block size for performance.
    # status=none suppresses output from dd itself, keeping the main loop clean.
    dd if=/dev/urandom of="${output_file}" bs=1M count=${file_size_mb} status=none
' -- {} "${TARGET_DIR}" "${AVG_FILE_SIZE_MB}"

echo "---"
echo "Disk population complete."
df -h "${TARGET_DIR}"
