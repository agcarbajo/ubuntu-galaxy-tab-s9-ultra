#!/bin/bash
# Experimental SM-X910 session helpers. Does not install or flash anything.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
base=${UBUNTU_WORKDIR:-/root/ubuntu-gts9u}
kernel_tree=${KERNEL_WORKTREE:-$base/build/linux-src-gts9uwifi}
build_dir=${KERNEL_BUILD_DIR:-$base/build/linux-gts9uwifi}
module_dir=$base/build/npu-session-module
out=${NPU_SESSION_OUT:-$base/out/npu-session}
if [ -z "${NPU_POWER_KEEPER:-}" ]; then
    : "${ANDROID_NDK:?Set ANDROID_NDK to the unpacked r26d directory}"
    : "${QNN_HEADERS:?Set QNN_HEADERS to the compatible QAIRT 2.45 API headers}"
    # The pinned QAIRT 2.45.0 runtime reports coreApiVersion (2, 34).  A keeper
    # compiled against headers with a higher QNN_API_VERSION_MINOR bakes in a
    # gate that rejects that one provider at startup ("No compatible HTP
    # provider" -> CDSP power bootstrap failure; 2026-12-25 incident, see
    # docs/npu-status.md "Keeper header skew").  The tested build used
    # geniex-qairt-plugin@9b98a38 headers (QNN API 2.27).
    hdr_common=$QNN_HEADERS/QnnCommon.h
    test -f "$hdr_common" || {
        echo "QNN_HEADERS does not contain QnnCommon.h" >&2
        exit 1
    }
    hdr_major=$(sed -n 's/^#define QNN_API_VERSION_MAJOR \([0-9][0-9]*\).*/\1/p' "$hdr_common")
    hdr_minor=$(sed -n 's/^#define QNN_API_VERSION_MINOR \([0-9][0-9]*\).*/\1/p' "$hdr_common")
    { test -n "$hdr_major" && test -n "$hdr_minor"; } || {
        echo "cannot read QNN_API_VERSION_MAJOR/MINOR from $hdr_common" >&2
        exit 1
    }
    echo "QNN headers: API $hdr_major.$hdr_minor"
    if [ "$hdr_major" != "2" ] || [ "$hdr_minor" -gt 34 ]; then
        echo "Header API $hdr_major.$hdr_minor is incompatible with the pinned 2.45.0 runtime (reports 2.34); the keeper gate would reject the only HTP provider. Use MINOR <= 34; the tested generation is 2.27 (geniex-qairt-plugin@9b98a38)." >&2
        exit 1
    fi
    if [ "$hdr_minor" != "27" ]; then
        echo "Warning: header MINOR $hdr_minor differs from the tested 27; re-validate before installing." >&2
    fi
fi
mkdir -p "$module_dir" "$out/bin" "$out/modules" "$module_dir/uapi/misc"
test -f "$kernel_tree/drivers/misc/fastrpc.c" || {
    echo "KERNEL_WORKTREE does not contain drivers/misc/fastrpc.c" >&2
    exit 1
}
test -f "$build_dir/Module.symvers" || {
    echo "KERNEL_BUILD_DIR is not a prepared build for KERNEL_WORKTREE" >&2
    exit 1
}
patch_file=$repo/kernel/patches/fastrpc-prepared-cdsp-module.patch
case "$(cat "$build_dir/include/config/kernel.release")" in
    7.2.8*|7.2.9*) patch_file=$repo/kernel/patches/fastrpc-prepared-cdsp-module-7.2.8.patch ;;
esac
# Check compatibility before doing any compilation.  This patch intentionally
# targets the exact upstream FastRPC source used by the running kernel.
cp "$kernel_tree/drivers/misc/fastrpc.c" "$module_dir/gts9u_fastrpc_prepared.c"
patch --batch --fuzz=0 --dry-run -d "$module_dir" -p1 \
    < "$patch_file" >/dev/null || {
    echo "KERNEL_WORKTREE does not match the FastRPC patch; use the exact source tree for this kernel" >&2
    exit 1
}
CDSP_OUT_DIR="$out/modules" bash "$repo/scripts/build-cdsp-module.sh"
cp "$kernel_tree/drivers/misc/fastrpc.c" "$module_dir/gts9u_fastrpc_prepared.c"
patch --batch --fuzz=0 -d "$module_dir" -p1 < "$patch_file"
cp "$repo/kernel/drivers/gts9u_cdsp_intents_probe.c" "$module_dir/"
printf 'obj-m += gts9u_fastrpc_prepared.o gts9u_cdsp_intents_probe.o\n' > "$module_dir/Makefile"
export PATH=/usr/lib/llvm-22/bin:$PATH
make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 M="$module_dir" modules
for name in gts9u_fastrpc_prepared gts9u_cdsp_intents_probe; do
    cp "$module_dir/$name.ko" "$out/modules/"
    "$build_dir/scripts/sign-file" sha256 "$build_dir/certs/signing_key.pem" \
        "$build_dir/certs/signing_key.x509" "$out/modules/$name.ko"
done
if [ -n "${NPU_POWER_KEEPER:-}" ]; then
    # Allows the pinned Android SDK build to run on a separate build host.
    install -m0755 "$NPU_POWER_KEEPER" "$out/bin/npu-power-keeper"
else
    cc=$ANDROID_NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android30-clang
    "$cc" -O2 -Wall -Wextra -Werror -I "$QNN_HEADERS" \
        "$repo/scripts/npu-power-keeper.c" -ldl -o "$out/bin/npu-power-keeper"
fi
cp "$kernel_tree/include/uapi/misc/fastrpc.h" "$module_dir/uapi/misc/"
aarch64-linux-gnu-gcc -O2 -Wall -Wextra -Werror -static -pthread \
    -I "$module_dir/uapi" "$repo/scripts/npu-bootstrap-traffic.c" \
    -o "$out/bin/npu-bootstrap-traffic"
install -m0755 "$repo/scripts/run-npu-session.py" "$out/bin/"
install -m0644 "$repo/configs/npu/gts9u-npu.service" "$out/"
install -m0755 "$repo/configs/npu/gts9u-npu-sleep" "$out/"
install -m0644 "$repo/configs/npu/70-gts9u-npu.rules" "$out/"
echo "Built experimental NPU session in $out"
