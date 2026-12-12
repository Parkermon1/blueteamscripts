#!/usr/bin/env bash

FOLDER="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/Blue Team Checks/CyberPatriot_Config_Sorted"

getDestination() {
    local template="$1" first_line destination
    IFS= read -r first_line < "$template" || [[ -n "$first_line" ]] || return 1
    [[ "$first_line" =~ ^#[[:space:]]+(/[^[:space:]]+)[[:space:]]*$ ]] || return 1
    destination="${BASH_REMATCH[1]}"
    printf '%s\n' "$destination"
}

replace_files() {
    local backup="$HOME/Desktop/Backups" file result filename target_backup
    mkdir -p -- "$backup" || return 1
    for file in "$FOLDER"/Replace/*.txt; do
        [[ -f "$file" ]] || continue
        result=$(getDestination "$file") || { printf 'Invalid destination header: %s\n' "$file" >&2; continue; }
        [[ -f "$result" ]] || { printf 'Destination missing: %s\n' "$result" >&2; continue; }
        filename="$(basename -- "$result")"
        target_backup="$backup/${filename}.$(date +%Y%m%d_%H%M%S).bak"
        if cp -p -- "$result" "$target_backup"; then
            if tail -n +2 -- "$file" > "${result}.cyberpatriot.tmp" && cat -- "${result}.cyberpatriot.tmp" > "$result"; then
                printf 'Replaced: %s (backup: %s)\n' "$result" "$target_backup"
            else
                printf 'Replacement failed: %s\n' "$result" >&2
            fi
            rm -f -- "${result}.cyberpatriot.tmp"
        else
            printf 'Backup failed: %s\n' "$result" >&2
        fi
    done
}

setupPAM() {
    local file result filename
    for file in "$FOLDER"/Merges/pam_configs_faillock/*.txt; do
        [[ -f "$file" ]] || continue
        result=$(getDestination "$file") || { printf 'Invalid destination header: %s\n' "$file" >&2; continue; }
        filename="$(basename -- "$result")"
        if [[ -e "$result" ]]; then
            printf 'Already exists: %s\n' "$filename"
        elif tail -n +2 -- "$file" > "$result"; then
            printf 'Created: %s\n' "$result"
        else
            printf 'Creation failed: %s\n' "$result" >&2
        fi
    done
}

findParameter() {
    local line="$1"
    line="${line#"${line%%[![:space:]]*}"}"
    printf '%s\n' "${line%%[=[:space:]]*}"
}

makeJson() {
    local inputFile="$1" outputFile="$2"
    [[ -f "$inputFile" ]] || return 1
    awk '
    function escapeJson(s) {
        gsub(/\\/, "\\\\", s)
        gsub(/"/, "\\\"", s)
        gsub(/\t/, "\\t", s)
        gsub(/\r/, "\\r", s)
        return s
    }
    BEGIN { print "["; first = 1 }
    {
        line = $0
        sub(/^[[:space:]]+/, "", line)
        sub(/[[:space:]]+$/, "", line)
        if (line == "") next
        commented = "false"
        if (line ~ /^#/) {
            commented = "true"
            sub(/^#[[:space:]]*/, "", line)
        }
        if (line == "") next
        pos = index(line, "=")
        if (pos > 0) {
            name = substr(line, 1, pos - 1)
            value = substr(line, pos + 1)
        } else {
            if (!match(line, /[[:space:]]+/)) next
            pos = RSTART
            name = substr(line, 1, pos - 1)
            value = substr(line, pos + RLENGTH)
        }
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
        if (name !~ /^[A-Za-z_][A-Za-z0-9_.-]*$/) next
        if (value == "") next
        if (line !~ /=/ && value ~ /[[:space:]]/) next
        name = escapeJson(name)
        value = escapeJson(value)
        if (!first) printf ",\n"
        printf "  {\"name\":\"%s\",\"value\":\"%s\",\"commented\":%s}", name, value, commented
        first = 0
    }
    END { print "\n]" }
    ' "$inputFile" > "$outputFile"
}

compareValues() {
    local originalFile="$1" templateFile="$2"
    jq -r --slurpfile original "$originalFile" '
        .[] as $expected |
        [$original[0][] | select(.name == $expected.name)] as $matches |
        [$matches[] | select(.commented == false)] as $active |
        if ($matches | length) == 0 then
            "MISSING: \($expected.name) (expected: \($expected.value))"
        elif $expected.commented == true then
            if ($active | length) > 0 then
                "SHOULD BE COMMENTED: \($expected.name)"
            else
                "CORRECT: \($expected.name) is commented"
            end
        elif ($active | length) == 0 then
            "COMMENTED: \($expected.name) (expected: \($expected.value))"
        elif ($active | length) > 1 then
            "DUPLICATE: \($expected.name) has \($active | length) active entries"
        elif $active[0].value != $expected.value then
            "INCORRECT: \($expected.name) (expected: \($expected.value), found: \($active[0].value))"
        else
            "CORRECT: \($expected.name) = \($active[0].value)"
        end
    ' "$templateFile"
}

createParameterList() {
    jq -r '.[].name' "$1"
}

merge_files() {
    local tempDir file result
    tempDir=$(mktemp -d) || return 1
    for file in "$FOLDER"/Merge/*.txt "$FOLDER"/Merges/*.txt; do
        [[ -f "$file" ]] || continue
        result=$(getDestination "$file") || { printf 'Invalid destination header: %s\n' "$file" >&2; continue; }
        [[ -f "$result" ]] || { printf 'FILE MISSING: %s\n' "$result" >&2; continue; }
        if ! makeJson "$file" "$tempDir/template.json" || ! makeJson "$result" "$tempDir/original.json"; then
            printf 'Parsing failed: %s\n' "$result" >&2
            continue
        fi
        if ! jq -e 'type == "array"' "$tempDir/template.json" > /dev/null || ! jq -e 'type == "array"' "$tempDir/original.json" > /dev/null; then
            printf 'Invalid JSON: %s\n' "$result" >&2
            continue
        fi
        printf '\nChecking: %s\n' "$result"
        compareValues "$tempDir/original.json" "$tempDir/template.json"
    done
    rm -rf -- "$tempDir"
}

case "${1:-merge}" in
    merge) merge_files; printf 'Remember to reload sysctl and system to gain points\n';;
    replace) replace_files; printf 'Remember to reload sysctl and system to gain points\n';;
    pam) setupPAM; printf 'Remember to reload sysctl and system to gain points\n';;
    *) printf 'Usage: %s {merge|replace|pam}\n' "$0" >&2; exit 1 ;;
esac
