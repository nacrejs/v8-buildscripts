#!/bin/bash
set -e
#
# Builds the V8 static libraries for one native macOS variant into
# dist/macos-<variant>/.
#
# Usage: build-macos.sh --variant <variant> [--v8-dir <path>] [-- <ninja args>]
#
# Variants: arm64, x64
#
# Mirrors build-ios.sh's per-module static archive layout (instead of a
# monolith) so Apple targets share identical embedder link flags and headers.
#

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
source "$ROOT_DIR/config.env"

V8_DIR="$ROOT_DIR/.v8/v8"
VARIANT=""
CC_WRAPPER=""
NINJA_ARGS=()

usage() {
    cat <<EOF
Usage: $(basename "$0") --variant <variant> [--v8-dir <path>]
                        [--cc-wrapper <bin>] [-- <ninja args>]

  --variant           arm64 | x64
  --cc-wrapper <bin>  Compiler launcher (e.g. sccache), passed to gn as
                      cc_wrapper. Must be on PATH.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --variant)      VARIANT="$2"; shift 2 ;;
        --variant=*)    VARIANT="${1#*=}"; shift ;;
        --v8-dir)       V8_DIR="$2"; shift 2 ;;
        --v8-dir=*)     V8_DIR="${1#*=}"; shift ;;
        --cc-wrapper)   CC_WRAPPER="$2"; shift 2 ;;
        --cc-wrapper=*) CC_WRAPPER="${1#*=}"; shift ;;
        --)          shift; NINJA_ARGS=("$@"); break ;;
        -h|--help)   usage; exit 0 ;;
        *)           echo "Unknown argument: $1" >&2; usage >&2; exit 1 ;;
    esac
done

case "$VARIANT" in
    arm64) CPU=arm64 ;;
    x64)   CPU=x64   ;;
    *) echo "Invalid --variant '$VARIANT'" >&2; usage >&2; exit 1 ;;
esac

[ "$(uname)" = "Darwin" ] || { echo "Apple variants require a macOS host." >&2; exit 1; }

MODULES=(
    cppgc_base
    torque_generated_definitions
    torque_generated_initializers
    v8_base_without_compiler
    v8_bigint
    v8_compiler
    v8_heap_base
    v8_heap_base_headers
    v8_libbase
    v8_libplatform
    v8_snapshot
)

# Keep object layout, visibility, and stdlib flags aligned with build-ios.sh:
# system libc++, pointer compression / sandbox / caged heap off, JIT enabled
# (v8_enable_lite_mode=false; hosts without allow-jit can still pass
# --jitless at runtime), and PartitionAlloc / allocator shim off so static
# archives do not intercept macOS malloc zones.
#
# is_official_build implies ThinLTO (emits bitcode instead of object code) and
# PGO (expects profdata), so both are disabled explicitly.
GN_ARGS="
    target_os=\"mac\"
    mac_deployment_target=\"$MACOS_DEPLOYMENT_TARGET\"
    treat_warnings_as_errors=false
    icu_use_data_file=false
    use_custom_libcxx=false
    use_allocator_shim=false
    use_partition_alloc_as_malloc=false
    is_component_build=false
    is_debug=false
    is_official_build=true
    chrome_pgo_phase=0
    use_thin_lto=false
    v8_control_flow_integrity=false
    v8_monolithic=false
    v8_static_library=true
    v8_expose_public_symbols=true
    v8_use_external_startup_data=false
    v8_enable_lite_mode=false
    v8_enable_sandbox=false
    v8_enable_debugging_features=false
    v8_enable_i18n_support=false
    v8_enable_temporal_support=false
    v8_enable_pointer_compression=false
    v8_enable_v8_checks=false
    v8_enable_webassembly=false
    cppgc_enable_caged_heap=false
    symbol_level=0
"

if [ -n "$CC_WRAPPER" ]; then
    GN_ARGS="$GN_ARGS cc_wrapper=\"$CC_WRAPPER\""
fi

OUTFOLDER="out.gn/macos-$VARIANT-release"
DIST="$ROOT_DIR/dist/macos-$VARIANT"

cd "$V8_DIR"

archive_lib() {
    local name="$1" objects="$2" o
    local existing=()
    # shellcheck disable=SC2086 -- deliberate glob expansion
    for o in $objects; do [ -e "$o" ] && existing+=("$o"); done
    if [ ${#existing[@]} -eq 0 ]; then
        echo "note: $name has no objects, writing an empty archive"
        printf '!<arch>\n' > "$DIST/lib/$name.a"
        return
    fi
    ar r "$DIST/lib/$name.a" "${existing[@]}"
    strip -S -x "$DIST/lib/$name.a" 2>/dev/null || true
}

rm -rf "$OUTFOLDER"
gn gen "$OUTFOLDER" --args="$GN_ARGS target_cpu=\"$CPU\" v8_target_cpu=\"$CPU\""

echo "Building macos-$VARIANT: $(date)"
ninja "${NINJA_ARGS[@]}" -C "$OUTFOLDER" "${MODULES[@]}" inspector
echo "Finished macos-$VARIANT: $(date)"

mkdir -p "$DIST/lib" "$DIST/include"

for MODULE in "${MODULES[@]}"; do
    archive_lib "lib$MODULE" "$OUTFOLDER/obj/$MODULE/*.o"
done

ZLIB_OBJS="$OUTFOLDER/obj/third_party/zlib/zlib/*.o"
if [ "$CPU" = "arm64" ]; then
    for simd in zlib_adler32_simd zlib_arm_crc32 zlib_data_chunk_simd zlib_inflate_chunk_simd; do
        ZLIB_OBJS="$ZLIB_OBJS $OUTFOLDER/obj/third_party/zlib/$simd/*.o"
    done
fi
ZLIB_OBJS="$ZLIB_OBJS $OUTFOLDER/obj/third_party/zlib/google/compression_utils_portable/*.o"
archive_lib "libzip" "$ZLIB_OBJS"

archive_lib "libcrdtp" "$OUTFOLDER/obj/third_party/inspector_protocol/crdtp/*.o"
archive_lib "libcrdtp_platform" "$OUTFOLDER/obj/third_party/inspector_protocol/crdtp_platform/*.o"
archive_lib "libinspector" "$OUTFOLDER/obj/src/inspector/inspector/*.o"
archive_lib "libinspector_string_conversions" "$OUTFOLDER/obj/src/inspector/inspector_string_conversions/*.o"

THIRD_PARTY_OBJS=$(find "$OUTFOLDER/obj/third_party" -name "*.o" \
    ! -path "*/zlib/*" ! -path "*/inspector_protocol/*" ! -path "*/rust/*" 2>/dev/null)
archive_lib "libv8_third_party" "$THIRD_PARTY_OBJS $OUTFOLDER/obj/libm/*.o"

rsync -a --delete "$V8_DIR/include/" "$DIST/include/"
mkdir -p "$DIST/include/inspector"
cp "$OUTFOLDER/gen/include/inspector/"*.h "$DIST/include/inspector/"

echo "$V8_VERSION" > "$DIST/V8_VERSION"
du -sh "$DIST/lib"
