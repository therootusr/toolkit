#!/bin/bash

# Exit on any error, undefined variables, or pipe failures
set -euo pipefail

# A script to generate log data continuously, writing at a specified rate per second
# and rotating files when they reach the maximum file size limit.
# Uses base64 encoding to ensure all generated data is printable.
#
# Strategy: Write specified amount of data per second, rotating files when size
# limit is reached. Handles carryover if disk I/O is slow.

# --- Global Configuration Variables ---
# These will be initialized by f_init() function
DATA_RATE_MB_PER_SEC=""    # How much data to generate per second
MAX_FILE_SIZE_MB=""        # Maximum size of each file before rotation
BLOCK_SIZE_KB=""           # Block size for data generation
MAX_TOTAL_DATA_MB=""       # Maximum total data to write (0 = unlimited)
TARGET_DIR=""              # Target directory for files (set by f_parse_cli_args)
FILENAME_PREFIX=""         # Prefix for generated filenames

# ================================================================================
# Get file size in bytes (portable across Linux/macOS)
function f_get_file_size() {
    if [ -f "$1" ]; then
        # Try Linux stat first, then macOS stat
        stat -c%s "$1" 2>/dev/null || stat -f%z "$1" 2>/dev/null || echo "0"
    else
        echo "0"
    fi
}

# ================================================================================
# Convert input bytes to expected output bytes after base64 encoding
# Uses conservative 1.4x expansion ratio to account for newlines and padding
function f_input_to_output_bytes() {
    local input_bytes=$1
    echo $(( (input_bytes * 14) / 10 ))
}

# ================================================================================
# Convert required output bytes to needed input bytes for base64 encoding
# Uses conservative 1.4x expansion ratio
function f_output_to_input_bytes() {
    local output_bytes=$1
    echo $(( (output_bytes * 10) / 14 ))
}

# --- Function Definitions ---

# ================================================================================
# Function to handle graceful exit on Ctrl+C
function f_cleanup() {
    local current_file="$1"

    echo -e "\nINFO: Exiting data generator. Cleaning up..."
    # Close current file if it exists
    if [ -n "$current_file" ] && [ -f "$current_file" ]; then
        echo "INFO: Final size of current file: $(du -h "$current_file" | cut -f1)"
    fi
    exit 0
}

# ================================================================================
# Function to display usage instructions
function f_usage() {
    echo "Usage: $0 <target_directory> [options]" >&2
    echo "  <target_directory>: The directory where log files will be created." >&2
    echo "" >&2
    echo "Options:" >&2
    echo "  --data-rate-mb-per-sec <MB>   Data generation rate per second in MB (default: 1)" >&2
    echo "  --max-file-size-mb <MB>       Maximum size of each file before rotation in MB (default: 1024)" >&2
    echo "  --block-size-kb <KB>          Block size in KB for data generation (default: 64)" >&2
    echo "  --max-total-data-mb <MB>      Maximum total data to write in MB, 0=unlimited (default: 0)" >&2
    echo "  --filename-prefix <PREFIX>    Prefix for generated filenames (default: random_file)" >&2
    echo "" >&2
    echo "Examples:" >&2
    echo "  $0 /tmp/logs" >&2
    echo "  $0 /tmp/logs --data-rate-mb-per-sec 2 --max-file-size-mb 30" >&2
    echo "  $0 /tmp/logs --data-rate-mb-per-sec 5 --max-file-size-mb 100 --max-total-data-mb 1000" >&2
    echo "  $0 /tmp/logs --filename-prefix myapp.log --data-rate-mb-per-sec 10" >&2
    exit 1
}

# ================================================================================
# Initialize configuration variables with default values
function f_init() {
    # How much data to generate per second (1 MiB default)
    DATA_RATE_MB_PER_SEC=1

    # Maximum size of each file before rotation (default: 1024 MiB)
    MAX_FILE_SIZE_MB=1024

    # Block size in KB for data generation (64KB blocks provide good granular control)
    BLOCK_SIZE_KB=64

    # Maximum total data to write (0 = unlimited, default)
    MAX_TOTAL_DATA_MB=0

    # Default filename prefix
    FILENAME_PREFIX="random_file"
}

# ================================================================================
# Parse CLI arguments and update configuration
function f_parse_cli_args() {
    # Handle help first (can be called without target directory)
    if [ $# -eq 1 ] && [[ "$1" == "--help" || "$1" == "-h" ]]; then
        f_usage
    fi

    # First argument must be the target directory
    if [ $# -eq 0 ]; then
        echo "FATAL: No target directory specified." >&2
        f_usage
    fi

    local target_dir="$1"
    shift  # Remove target directory from arguments

    # Validate target directory path (basic validation)
    if [[ "$target_dir" =~ ^- ]]; then
        echo "FATAL: Target directory cannot start with '-': $target_dir" >&2
        f_usage
    fi

    # Parse remaining optional arguments
    while [ $# -gt 0 ]; do
        case "$1" in
            --data-rate-mb-per-sec)
                if [ -z "$2" ] || [[ "$2" =~ ^-- ]]; then
                    echo "FATAL: --data-rate-mb-per-sec requires a value" >&2
                    f_usage
                fi
                DATA_RATE_MB_PER_SEC="$2"
                shift 2
                ;;
            --max-file-size-mb)
                if [ -z "$2" ] || [[ "$2" =~ ^-- ]]; then
                    echo "FATAL: --max-file-size-mb requires a value" >&2
                    f_usage
                fi
                MAX_FILE_SIZE_MB="$2"
                shift 2
                ;;
            --block-size-kb)
                if [ -z "$2" ] || [[ "$2" =~ ^-- ]]; then
                    echo "FATAL: --block-size-kb requires a value" >&2
                    f_usage
                fi
                BLOCK_SIZE_KB="$2"
                shift 2
                ;;
            --max-total-data-mb)
                if [ -z "$2" ] || [[ "$2" =~ ^-- ]]; then
                    echo "FATAL: --max-total-data-mb requires a value" >&2
                    f_usage
                fi
                MAX_TOTAL_DATA_MB="$2"
                shift 2
                ;;
            --filename-prefix)
                if [ -z "$2" ] || [[ "$2" =~ ^-- ]]; then
                    echo "FATAL: --filename-prefix requires a value" >&2
                    f_usage
                fi
                FILENAME_PREFIX="$2"
                shift 2
                ;;
            --help|-h)
                f_usage
                ;;
            -*)
                echo "FATAL: Unknown option $1" >&2
                f_usage
                ;;
            *)
                echo "FATAL: Unexpected argument '$1'. Target directory must be specified first." >&2
                f_usage
                ;;
        esac
    done

    # Validate numeric values
    if ! [[ "$DATA_RATE_MB_PER_SEC" =~ ^[0-9]+$ ]] || [ "$DATA_RATE_MB_PER_SEC" -le 0 ]; then
        echo "FATAL: --data-rate-mb-per-sec must be a positive integer (got: $DATA_RATE_MB_PER_SEC)" >&2
        exit 1
    fi

    if ! [[ "$MAX_FILE_SIZE_MB" =~ ^[0-9]+$ ]] || [ "$MAX_FILE_SIZE_MB" -le 0 ]; then
        echo "FATAL: --max-file-size-mb must be a positive integer (got: $MAX_FILE_SIZE_MB)" >&2
        exit 1
    fi

    if ! [[ "$BLOCK_SIZE_KB" =~ ^[0-9]+$ ]] || [ "$BLOCK_SIZE_KB" -le 0 ]; then
        echo "FATAL: --block-size-kb must be a positive integer (got: $BLOCK_SIZE_KB)" >&2
        exit 1
    fi

    if ! [[ "$MAX_TOTAL_DATA_MB" =~ ^[0-9]+$ ]] || [ "$MAX_TOTAL_DATA_MB" -lt 0 ]; then
        echo "FATAL: --max-total-data-mb must be a non-negative integer (got: $MAX_TOTAL_DATA_MB)" >&2
        exit 1
    fi

    # Set the global target directory
    TARGET_DIR="$target_dir"
}

# ================================================================================
# Function to generate a new filename
function f_generate_filename() {
    local target_dir="$1"

    local date=$(date +%Y%m%d)
    local timestamp=$(date +%H%M%S)
    local random_pid=$RANDOM

    local filename="${FILENAME_PREFIX}.${date}-${timestamp}.${random_pid}"
    echo "${target_dir}/${filename}"
}



# ================================================================================
# Start a new file (file rotation)
function f_start_new_file() {
    local previous_file="$1"
    local target_dir="$2"

    # Close previous file info if exists
    if [ -n "$previous_file" ] && [ -f "$previous_file" ]; then
        local file_size=$(du -h "$previous_file" | cut -f1)
        echo "INFO: Completed file: $(basename "$previous_file") (${file_size})" >&2
    fi

    # Generate new filename
    local new_file=$(f_generate_filename "$target_dir")
    echo "INFO: ----------------------------------------------------" >&2
    echo "INFO: $(date): Starting new file: $(basename "$new_file")" >&2

    # Create the file (empty initially)
    touch "$new_file"

    # Return the new filename
    echo "$new_file"
}

# ================================================================================
# Write data for regular seconds (undershooting)
function f_write_regular_second() {
    local file_path="$1"
    local block_size_kb="$2"
    local block_count="$3"

    if [ $block_count -gt 0 ]; then
        # Generate data, base64 encode it, and append to file
        dd if=/dev/urandom bs=${block_size_kb}k count=${block_count} 2>/dev/null | \
            base64 >> "$file_path"
    fi
}

# ================================================================================
# Write data with size limit awareness to prevent overshooting
# Returns the number of blocks that still need to be written (0 if all written)
function f_write_with_limit() {
    local file_path="$1"
    local block_size_kb="$2"
    local target_block_count="$3"
    local max_file_size_mb="$4"

    # Calculate how much space is left in the file
    local current_bytes=$(f_get_file_size "$file_path")
    local max_bytes=$((max_file_size_mb * 1024 * 1024))
    local remaining_bytes=$((max_bytes - current_bytes))

    if [ $remaining_bytes -le 0 ]; then
        # File is already at or over limit, all blocks remain to be written
        echo "$target_block_count"
        return
    fi

    # Calculate how much output data we were planning to write (after base64 encoding)
    local planned_input_bytes=$((target_block_count * block_size_kb * 1024))
    local planned_bytes=$(f_input_to_output_bytes "$planned_input_bytes")

    # Write only what fits
    if [ $planned_bytes -le $remaining_bytes ]; then
        # Write the full amount
        f_write_regular_second "$file_path" "$block_size_kb" "$target_block_count"
        echo "0"  # All blocks written, none remaining
    else
        # Write only what fits (calculate reduced block count)
        # Convert remaining output bytes to input bytes, then to block count
        local max_input_bytes=$(f_output_to_input_bytes "$remaining_bytes")
        local max_block_count=$((max_input_bytes / (block_size_kb * 1024)))
        if [ $max_block_count -gt 0 ]; then
            f_write_regular_second "$file_path" "$block_size_kb" "$max_block_count"
        fi
        local remaining_blocks=$((target_block_count - max_block_count))
        echo "$remaining_blocks"  # Return remaining blocks to be written
    fi
}



# ================================================================================
# Prepare and validate the target directory
function f_prepare_directory() {
    local target_dir="$1"

    # Check if the target directory exists. If not, create it.
    if [ ! -d "$target_dir" ]; then
        echo "INFO: Directory '$target_dir' not found. Creating it..."
        mkdir -p "$target_dir"
        if [ $? -ne 0 ]; then
            echo "FATAL: Failed to create directory '$target_dir'. Please check permissions." >&2
            exit 1
        fi
    fi

    # Check if the directory is writable.
    if [ ! -w "$target_dir" ]; then
        echo "FATAL: Directory '$target_dir' is not writable." >&2
        exit 1
    fi
}

# ================================================================================
# Display startup information
function f_show_startup_info() {
    local target_dir="$1"
    local block_count_per_second="$2"
    local data_per_minute_mb=$((DATA_RATE_MB_PER_SEC * 60))  # Calculate locally for display
    local max_total_data_display="unlimited"

    if [ "$MAX_TOTAL_DATA_MB" -gt 0 ]; then
        max_total_data_display="${MAX_TOTAL_DATA_MB}mb"
    fi

    echo "================================================================================"
    echo "FILE GENERATOR CONFIGURATION"
    echo "================================================================================"
    echo "target_directory=${target_dir}"
    echo "filename_prefix=${FILENAME_PREFIX}"
    echo "data_rate_mb_per_sec=${DATA_RATE_MB_PER_SEC}  data_rate_mb_per_min=${data_per_minute_mb}"
    echo "block_size_kb=${BLOCK_SIZE_KB}  blocks_per_second=${block_count_per_second}"
    echo "max_file_size_mb=${MAX_FILE_SIZE_MB}"
    echo "max_total_data_mb=${max_total_data_display}"
    echo "================================================================================"
    echo "OPERATION: Starting continuous log generation. Press Ctrl+C to stop."
    echo "STRATEGY: Generate data continuously, rotating files when size limit is reached."
    echo "================================================================================"
}

# ================================================================================
# Main function
function f_main() {
    # Initialize configuration with defaults
    f_init

    # Parse CLI arguments (sets global variables including TARGET_DIR)
    f_parse_cli_args "$@" || f_usage
    local target_dir="$TARGET_DIR"

    # Calculate derived values locally (no need for globals)
    local data_per_second_mb=$DATA_RATE_MB_PER_SEC
    local data_per_second_bytes=$((data_per_second_mb * 1024 * 1024))
    local adjusted_input_bytes=$(f_output_to_input_bytes "$data_per_second_bytes")
    local block_count_per_second=$((adjusted_input_bytes / (BLOCK_SIZE_KB * 1024)))

    # After calculating block_count_per_second
    if [ $block_count_per_second -eq 0 ]; then
        local input_bytes=$((BLOCK_SIZE_KB * 1024))
        local output_bytes=$(f_input_to_output_bytes "$input_bytes")
        local min_rate_mb=$((output_bytes / (1024 * 1024)))
        # Ensure minimum is at least 1 MB/s
        if [ $min_rate_mb -eq 0 ]; then
            min_rate_mb=1
        fi
        echo "FATAL: Data rate too small. Minimum effective rate is ${min_rate_mb} MB/s" >&2
        exit 1
    fi

    # Prepare directory and show startup info
    f_prepare_directory "$target_dir"
    f_show_startup_info "$target_dir" "$block_count_per_second"

        # Initialize local variables
    local current_file=""
    local blocks_to_write=$block_count_per_second  # Start with normal per-second amount
    local second_counter=0
    local total_data_written_mb=0

    # Set up cleanup trap with current file
    trap 'f_cleanup "$current_file"' SIGINT

    # Start with the first file
    current_file=$(f_start_new_file "$current_file" "$target_dir")

    # Main Generation Loop - each iteration represents 1 second
    while true; do
        second_counter=$((second_counter + 1))

        # Check if we've reached the total data limit
        if [ "$MAX_TOTAL_DATA_MB" -gt 0 ] && [ "$total_data_written_mb" -ge "$MAX_TOTAL_DATA_MB" ]; then
            echo "INFO: $(date): Reached maximum total data limit of ${MAX_TOTAL_DATA_MB}MiB. Stopping."
            break
        fi

        # Show progress every 10 seconds
        if [ $((second_counter % 10)) -eq 0 ]; then
            local current_size=$(du -h "$current_file" | cut -f1)
            if [ "$MAX_TOTAL_DATA_MB" -gt 0 ]; then
                echo "INFO: $(date): Second ${second_counter} - Total: ${total_data_written_mb}/${MAX_TOTAL_DATA_MB}MB, Current file: ${current_size}"
            else
                echo "INFO: $(date): Second ${second_counter} - Total: ${total_data_written_mb}MB, Current file: ${current_size}"
            fi
        fi

        # Write all blocks for this second (may span multiple files)
        local remaining_blocks=$blocks_to_write
        local start_time=$(date +%s)

        local rotation_count=0  # Track consecutive rotations
        while [ "$remaining_blocks" -gt 0 ]; do
            local prev_remaining=$remaining_blocks
            remaining_blocks=$(f_write_with_limit "$current_file" "$BLOCK_SIZE_KB" "$remaining_blocks" "$MAX_FILE_SIZE_MB")

            # If there are still blocks remaining, current file is full - rotate
            if [ "$remaining_blocks" -gt 0 ]; then
                local current_size=$(du -h "$current_file" | cut -f1)
                echo "INFO: $(date): File size limit reached - File size: ${current_size}"
                current_file=$(f_start_new_file "$current_file" "$target_dir")
                rotation_count=$((rotation_count + 1))

                # Safety check: if we can't write to a new file immediately after rotation
                if [ "$rotation_count" -ge 1 ] && [ "$remaining_blocks" -eq "$prev_remaining" ]; then
                    echo "ERROR: Unable to write data to new file after rotation. Check disk space and permissions." >&2
                    exit 1
                fi
            else
                rotation_count=0  # Reset counter when we successfully write
            fi

            # Check if this is taking too long - if so, carry over to next second
            local current_time=$(date +%s)
            if [ $((current_time - start_time)) -ge 1 ]; then
                echo "WARNING: $(date): Write operations slow. Carrying over ${remaining_blocks} blocks to next second."
                break
            fi
        done

        # Calculate how much OUTPUT data was actually written this second (after base64 encoding)
        local blocks_written_this_second=$((blocks_to_write - remaining_blocks))
        local input_data_bytes=$((blocks_written_this_second * BLOCK_SIZE_KB * 1024))
        local output_bytes=$(f_input_to_output_bytes "$input_data_bytes")
        local data_written_this_second_mb=$((output_bytes / (1024 * 1024)))
        total_data_written_mb=$((total_data_written_mb + data_written_this_second_mb))

        # Next second: normal amount + any carryover from this second
        blocks_to_write=$((block_count_per_second + remaining_blocks))

        # Sleep for remaining time in this second (or 1 second if we finished quickly)
        local end_time=$(date +%s)
        local elapsed_time=$((end_time - start_time))
        local sleep_time=$((1 - elapsed_time))

        if [ $sleep_time -gt 0 ]; then
            sleep $sleep_time
        fi
    done
}

# --- Script Start ---
f_main "$@"
