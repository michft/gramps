# Sourced by both build scripts from mac/Kinledger.
out="../../build/native"
build_variant="${1-dev}"
if [[ $# -gt 1 || ( "$build_variant" != dev && "$build_variant" != prod ) ]]; then
    echo "Usage: $0 [dev|prod]" >&2
    exit 2
fi
if [[ "$build_variant" == prod ]]; then
    out="$out/prod"
fi

write_app_plist() {
    local destination="$1"
    cp Info.plist "$destination"
    if [[ "$build_variant" == prod ]]; then
        plutil -replace CFBundleIdentifier -string net.mich431.kinledger "$destination"
    fi
}
