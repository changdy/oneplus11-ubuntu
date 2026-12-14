#!/usr/bin/env bash
set -euo pipefail

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
ndk=/candidate/ndk-subset/android-ndk-r27d/toolchains/llvm/prebuilt/linux-x86_64
sysroot=$ndk/sysroot
resource=$(clang -print-resource-dir)
mkdir -p "$resource/lib/linux" "$work/src" /candidate/payload/bin /candidate/payload/lib
install -m 644 "$(find "$ndk" -name libclang_rt.builtins-aarch64-android.a -print -quit)" "$resource/lib/linux/"
test -r "$sysroot/usr/lib/aarch64-linux-android/34/liblog.so"

export CC="$work/aarch64-linux-android34-clang"
export CXX="$work/aarch64-linux-android34-clang++"
printf '#!/bin/sh\nexec clang --target=aarch64-linux-android34 --sysroot=%s --rtlib=compiler-rt -fuse-ld=lld "$@"\n' "$sysroot" >"$CC"
printf '#!/bin/sh\nexec clang++ --target=aarch64-linux-android34 --sysroot=%s --rtlib=compiler-rt -fuse-ld=lld "$@"\n' "$sysroot" >"$CXX"
chmod 755 "$CC" "$CXX"
export AR=ar RANLIB=ranlib STRIP=: LD=ld.lld

tar -xzf /candidate/fastrpc-v1.0.10-source.tgz -C "$work/src"
cd "$work/src"
mkdir -p m4
autoreconf -is
./configure --host=aarch64-linux-android --prefix=/usr
make -C src -j6 libcdsprpc.la
install -m 644 src/.libs/libcdsprpc.so /candidate/payload/lib/libcdsprpc.so

"$CC" -std=gnu11 -O2 -Wall -Wextra -Werror -I /qnn-headers /probe-salami-htp.c -ldl \
    -o /candidate/payload/bin/probe-salami-htp
"$CC" -std=gnu11 -O2 -Wall -Wextra -Werror -DFASTRPC_USERSPACE_HEADER \
    -I "$work/src/inc" /candidate/check-fastrpc-abi.c -o /candidate/payload/bin/check-fastrpc-abi
"$CC" -std=gnu11 -O2 -Wall -Wextra -Werror /candidate/check-android-qnn-libs.c -ldl \
    -o /candidate/payload/bin/check-android-qnn-libs
