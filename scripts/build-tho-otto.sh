#!/bin/bash -x
set -euo pipefail

BUILD_START=$(date +%s)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_DIR="${INSTALL_DIR:-/opt/cross-mint}"
SOURCES_DIR="${SOURCES_DIR:-${SCRIPT_DIR}/sources}"
BUILD_DIR="${BUILD_DIR:-${SCRIPT_DIR}/obj}"
TARGET="m68k-atari-mintelf"

THO_PREFIX="/usr"

THO_SYSROOT="${INSTALL_DIR}/${TARGET}/sys-root"

#tho-otto.de package version (pre-built GCC 15.2; binutils are built from source below)
GCC_PKG="gcc-15.2.0-mintelf-20250810-bin-linux64.tar.xz"

# binutils + GDB source: th-otto fork, branch binutils-2_45-mint (68b21257, 2025-08-24),
# the same tree as patches/binutils/binutils-2.45-mint-20250812.patch in willy40/crossmint.
GDB_BRANCH="binutils-2_45-mint"
GDB_SRC_ARCHIVE="th-otto-binutils-${GDB_BRANCH}.tar.gz"
GDB_SRC_DIR="binutils-${GDB_BRANCH}"

MINTLIB_ARCHIVE="mintlib-master.tar.gz"
MINTLIB_SRC_DIR="mintlib-master"

GEMLIB_ARCHIVE="gemlib-master.tar.gz"
GEMLIB_SRC_DIR="gemlib-master"

LIBCMINI_ARCHIVE="libcmini-master.tar.gz"
LIBCMINI_SRC_DIR="libcmini-master"

# GCC 16 (C only) built from GNU sources with Otto's 15.2 mintelf patch, replacing the
# pre-built GCC 15 driver in INSTALL_DIR. GCC16=0 keeps the pre-built GCC 15.2.
GCC16="${GCC16:-1}"
GCC16_VER="16.2.0"
GCC16_ARCHIVE="gcc-${GCC16_VER}.tar.xz"
GCC16_URL="https://ftp.gnu.org/gnu/gcc/gcc-${GCC16_VER}/${GCC16_ARCHIVE}"
# Otto's patch, vendored; also at willy40/crossmint 53ff5e25af1cd679bb60d46ab4e808d559ae5af2.
GCC16_MINT_PATCH="gcc-15.2.0-mint-20250810.patch"
GCC16_MINT_PATCH_URL="https://raw.githubusercontent.com/willy40/crossmint/53ff5e25af1cd679bb60d46ab4e808d559ae5af2/patches/gcc/${GCC16_MINT_PATCH}"

THO_BASE="https://tho-otto.de/download/mint"
# willy40/binutils: fork of th-otto/binutils; same archive bytes as the vendored file.
GH_BASE="https://github.com/willy40/binutils/archive/refs/heads"
FREEMINT_GH="https://github.com/freemint"
HATARI_GH="https://github.com/dgis/hatari.git"

export PATH="${INSTALL_DIR}/bin:${PATH}"

log()  { echo -e "\n\033[1;32m>>> $*\033[0m\n"; }
die()  { echo -e "\033[1;31mERROR: $*\033[0m" >&2; exit 1; }
elapsed() { local s=$(( $(date +%s) - BUILD_START )); printf "%02d:%02d" $((s/60)) $((s%60)); }

dl() {
    local dest="${SOURCES_DIR}/$1" url="$2"
    if [ -f "$dest" ]; then
        echo "exists: $1"
        return
    fi
    echo "downloading: $1"
    curl -L --fail --progress-bar -o "$dest" "$url"
}

check_deps() {
    log "Checking build dependencies..."
    local missing=()
    for cmd in curl tar xz gcc g++ make bison flex makeinfo; do
        command -v "$cmd" &>/dev/null || missing+=("$cmd")
    done
    for lib in libgmp-dev libmpfr-dev $([ "${GCC16}" = 1 ] && echo libmpc-dev libzstd-dev); do
        dpkg -s "$lib" &>/dev/null 2>&1 || missing+=("$lib")
    done
    [ ${#missing[@]} -eq 0 ] || die "Missing dependencies: ${missing[*]}"
    echo "OK"
}

download_sources() {
    log "STEP 1/7: downloading sources"
    mkdir -p "${SOURCES_DIR}"

    dl "${GCC_PKG}"          "${THO_BASE}/${GCC_PKG}"
    dl "${GDB_SRC_ARCHIVE}"  "${GH_BASE}/${GDB_BRANCH}.tar.gz"
    dl "${MINTLIB_ARCHIVE}"  "${FREEMINT_GH}/mintlib/archive/refs/heads/master.tar.gz"
    dl "${GEMLIB_ARCHIVE}"   "${FREEMINT_GH}/gemlib/archive/refs/heads/master.tar.gz"
    dl "${LIBCMINI_ARCHIVE}" "${FREEMINT_GH}/libcmini/archive/refs/heads/master.tar.gz"
    [ -d "${SOURCES_DIR}/hatari/.git" ] || git clone "${HATARI_GH}" "${SOURCES_DIR}/hatari"
    # GCC sources are over GitHub's 100 MB file limit: downloaded, checked by SHA256SUMS.
    dl "${GCC16_ARCHIVE}"    "${GCC16_URL}"
    dl "${GCC16_MINT_PATCH}" "${GCC16_MINT_PATCH_URL}"

    # Vendored archives must match SHA256SUMS (a truncated download is skipped by dl()).
    if [ -f "${SOURCES_DIR}/SHA256SUMS" ]; then
        (cd "${SOURCES_DIR}" && sha256sum -c SHA256SUMS) || die "Checksum mismatch in ${SOURCES_DIR}"
    fi

    log "Sources ready in ${SOURCES_DIR}"
}

build_hatari() {
    log "STEP 3/7: Build Hatari"
    mkdir -p "${SOURCES_DIR}/hatari/Release"
    cd "${SOURCES_DIR}/hatari/Release"
    cmake -DCMAKE_BUILD_TYPE=Release -DCMAKE_DISABLE_FIND_PACKAGE_Capstone=TRUE ..
    cmake --build . -j$(getconf _NPROCESSORS_ONLN)
    strip "${SOURCES_DIR}/hatari/Release/src/hatari"
    mkdir -p /opt/hatari
    cp "${SOURCES_DIR}/hatari/Release/src/hatari" /opt/hatari/hatari
    log "Hatari installed in /opt/hatari/hatari"
}

install_toolchain() {
    log "STEP 2/7: extracting pre-built GCC to ${THO_PREFIX}"

    tar -xJf "${SOURCES_DIR}/${GCC_PKG}"      -C /

    # Copy cross-tool binaries to INSTALL_DIR/bin/ (skip tools not needed in production)
    mkdir -p "${INSTALL_DIR}/bin"
    for f in "${THO_PREFIX}/bin/${TARGET}-"*; do
        name=$(basename "$f")
        case "$name" in
            *-lto-dump|*-gprof|*-gcov|*-gcov-tool|*-gcov-dump) continue ;;
        esac
        cp "$f" "${INSTALL_DIR}/bin/$name"
    done

    mkdir -p "${INSTALL_DIR}/lib64"
    cp -a "${THO_PREFIX}/lib64/gcc" "${INSTALL_DIR}/lib64/gcc"
    cp -a "${THO_PREFIX}/${TARGET}"  "${INSTALL_DIR}/${TARGET}"

    log "GCC ready"
    log "  binaries:  ${INSTALL_DIR}/bin/"
    log "  helpers:   ${INSTALL_DIR}/lib64/gcc/${TARGET}/15/"
    log "  tooldir:   ${INSTALL_DIR}/${TARGET}/bin/"
    log "  sysroot:   ${THO_SYSROOT}"
}

build_mintlib() {
    log "STEP 4/7: building MiNTLib (headers + libs)"

    local src="${BUILD_DIR}/${MINTLIB_SRC_DIR}"

    mkdir -p "${BUILD_DIR}"
    if [ ! -d "${src}" ]; then
        tar -xzf "${SOURCES_DIR}/${MINTLIB_ARCHIVE}" -C "${BUILD_DIR}"
        local extracted
        extracted=$(find "${BUILD_DIR}" -maxdepth 1 -mindepth 1 -type d -name "mintlib-*" | head -1)
        [ "$(basename "${extracted}")" = "${MINTLIB_SRC_DIR}" ] || \
            mv "${extracted}" "${src}"
    fi

    cd "${src}"

    # tz/ and sunrpc/ generate Atari-target data files via cross-linker — not needed here.
    sed -i 's/\btz\b//g; s/\bsunrpc\b//g' Makefile

    make -j$(nproc) SHELL=/bin/bash \
        CROSS_TOOL="${TARGET}" \
        prefix="${THO_SYSROOT}/usr" \
        includedir="${THO_SYSROOT}/usr/include" \
        libdir="${THO_SYSROOT}/usr/lib"

    make install SHELL=/bin/bash \
        CROSS_TOOL="${TARGET}" \
        prefix="${THO_SYSROOT}/usr" \
        includedir="${THO_SYSROOT}/usr/include" \
        libdir="${THO_SYSROOT}/usr/lib"

    log "MiNTLib installed in ${THO_SYSROOT}/usr"
}

build_gcc16() {
    log "STEP 4b/7: building GCC ${GCC16_VER} (C) with Otto's mintelf patch"

    local src="${BUILD_DIR}/gcc-${GCC16_VER}"
    local bld="${BUILD_DIR}/gcc16-build"
    mkdir -p "${BUILD_DIR}"

    if [ ! -d "${src}" ]; then
        tar -xJf "${SOURCES_DIR}/${GCC16_ARCHIVE}" -C "${BUILD_DIR}"

        # Sections that conflict on GCC 16 are dropped whole, so nothing is left half-applied:
        # MinGW host glue (gcc/Makefile.in), Ada, Modula-2, Fortran, libstdc++ (not built),
        # poly-int.h (struct->class only) and diagnostic-color.cc (moved in GCC 16).
        awk '
          /^diff --git / {
            skip = ($0 ~ / b\/(gcc\/Makefile\.in|gcc\/poly-int\.h|gcc\/diagnostic-color\.cc|gcc\/ada\/|gcc\/m2\/|libgfortran\/|libstdc\+\+-v3\/)/)
          }
          !skip
        ' "${SOURCES_DIR}/${GCC16_MINT_PATCH}" > "${BUILD_DIR}/gcc16-mint-core.patch"

        (cd "${src}" && patch -p1 -f --no-backup-if-mismatch < "${BUILD_DIR}/gcc16-mint-core.patch") \
            || die "Otto's patch does not apply to GCC ${GCC16_VER}"

        # The only part of the dropped gcc/Makefile.in hunks that is needed: the patch
        # restores dbxout.cc (stabs), which must be in OBJS and GTFILES or cc1 fails to link.
        sed -i 's|^\tdata-streamer-out.o \\$|&\n\tdbxout.o \\|' "${src}/gcc/Makefile.in"
        sed -i 's|\$(srcdir)/ipa-sra.cc \\$|$(srcdir)/ipa-sra.cc $(srcdir)/dbxout.cc \\|' "${src}/gcc/Makefile.in"
        [ "$(grep -c dbxout "${src}/gcc/Makefile.in")" = 2 ] || die "dbxout Makefile.in fixup failed"
    fi

    mkdir -p "${bld}"
    cd "${bld}"
    # binutils come from INSTALL_DIR (tooldir ${TARGET}/bin links to ../../bin).
    [ -f Makefile ] || \
    "${src}/configure" \
        --target="${TARGET}" \
        --prefix="${INSTALL_DIR}" \
        --with-sysroot="${THO_SYSROOT}" \
        --with-pkgversion="MiNT ELF GCC16" \
        --with-gcc-major-version-only \
        --with-gnu-as --with-gnu-ld \
        --disable-nls --disable-werror \
        --disable-threads --disable-libgomp --disable-libssp --disable-libcc1 \
        --disable-lto --disable-plugin --disable-decimal-float --disable-sjlj-exceptions \
        --without-newlib \
        --enable-languages=c

    make -j$(nproc) all-gcc
    make -j$(nproc) all-target-libgcc
    make install-strip-gcc install-target-libgcc

    "${INSTALL_DIR}/bin/${TARGET}-gcc" --version | head -1
    echo 'int f(int x) { return x * 3; }' | "${INSTALL_DIR}/bin/${TARGET}-gcc" -m68000 -O2 -x c -c - -o /dev/null \
        || die "GCC ${GCC16_VER} cannot compile"

    # Drop the pre-built GCC 15 (~140 MB: cc1, cc1plus, lto1, plugins, libstdc++, C++ headers).
    # GCC 16 lives in lib/ and libexec/; lib64/ holds only GCC 15. No C++ after this.
    rm -rf "${INSTALL_DIR}/lib64" \
           "${THO_SYSROOT}/usr/include/c++" \
           "${INSTALL_DIR}/${TARGET}/lib/libstdc++.modules.json"
    rm -f "${INSTALL_DIR}/bin/${TARGET}-"{c++,g++,g++-15,g++-15.2.0,gcc-15,gcc-15.2.0,cpp-15.2.0,gcc-ar,gcc-nm,gcc-ranlib} \
          "${INSTALL_DIR}/${TARGET}/bin/"{c++,g++,gdc}
    # Fail if anything left still points at GCC 15.
    if find "${INSTALL_DIR}" -xtype l | grep .; then die "dangling links after removing GCC 15"; fi
    echo 'int f(int x) { return x * 3; }' | "${INSTALL_DIR}/bin/${TARGET}-gcc" -m68000 -O2 -x c -c - -o /dev/null \
        || die "GCC ${GCC16_VER} broken after removing GCC 15"

    log "GCC ${GCC16_VER} installed in ${INSTALL_DIR}; pre-built GCC 15 removed"
}

build_gemlib() {
    log "STEP 5/7: building GEMlib"

    local src="${BUILD_DIR}/${GEMLIB_SRC_DIR}"

    mkdir -p "${BUILD_DIR}"
    if [ ! -d "${src}" ]; then
        tar -xzf "${SOURCES_DIR}/${GEMLIB_ARCHIVE}" -C "${BUILD_DIR}"
        local extracted
        extracted=$(find "${BUILD_DIR}" -maxdepth 1 -mindepth 1 -type d -name "gemlib-*" | head -1)
        [ "$(basename "${extracted}")" = "${GEMLIB_SRC_DIR}" ] || \
            mv "${extracted}" "${src}"
    fi

    cd "${src}"
    make -j$(nproc) CROSSPREFIX="${TARGET}-" \
        CFLAGS="-g -O0 -fdebug-prefix-map=${src}=/opt/gemlib-src"
    make install CROSSPREFIX="${TARGET}-" PREFIX="${THO_SYSROOT}/usr"

    log "GEMlib installed in ${THO_SYSROOT}/usr"
}

build_libcmini() {
    log "STEP 6/7: building libcmini"

    local src="${BUILD_DIR}/${LIBCMINI_SRC_DIR}"
    local dest="${INSTALL_DIR}/libcmini"

    mkdir -p "${BUILD_DIR}"
    if [ ! -d "${src}" ]; then
        tar -xzf "${SOURCES_DIR}/${LIBCMINI_ARCHIVE}" -C "${BUILD_DIR}"
        local extracted
        extracted=$(find "${BUILD_DIR}" -maxdepth 1 -mindepth 1 -type d -name "libcmini-*" | head -1)
        [ "$(basename "${extracted}")" = "${LIBCMINI_SRC_DIR}" ] || \
            mv "${extracted}" "${src}"
    fi

    cd "${src}"

    # Skip the 'tests' target — it links Atari executables before libcmini is installed.
    make -j$(nproc) CROSSPREFIX="${TARGET}-" dirs libs startups

    mkdir -p "${dest}/include" "${dest}/lib"
    make CROSSPREFIX="${TARGET}-" \
        PREFIX="${dest}" \
        PREFIX_FOR_INCLUDE="${dest}/include" \
        PREFIX_FOR_LIB="${dest}/lib" \
        PREFIX_FOR_STARTUP="${dest}/lib" \
        install-include install-libs install-startup

    log "libcmini installed in ${dest}"
}

extract_binutils_src() {   # th-otto binutils-gdb tree, shared by binutils and GDB
    local src_parent="${BUILD_DIR}/gdb-src"
    mkdir -p "${BUILD_DIR}"
    if [ ! -d "${src_parent}/${GDB_SRC_DIR}" ]; then
        mkdir -p "${src_parent}"
        tar -xzf "${SOURCES_DIR}/${GDB_SRC_ARCHIVE}" -C "${src_parent}"
        local extracted
        extracted=$(find "${src_parent}" -maxdepth 1 -mindepth 1 -type d | head -1)
        [ "$(basename "${extracted}")" = "${GDB_SRC_DIR}" ] || \
            mv "${extracted}" "${src_parent}/${GDB_SRC_DIR}"
    fi
}

build_binutils() {
    log "STEP 2b/7: building binutils ${GDB_BRANCH} from source"

    extract_binutils_src
    local src="${BUILD_DIR}/gdb-src/${GDB_SRC_DIR}"
    local bld="${BUILD_DIR}/binutils-build"
    mkdir -p "${bld}"
    cd "${bld}"

    # Same targets as Otto's binary package (ld emulations m68kmintelf, m68kelf, m68kmint
    # and x86). __LIBC_CUSTOM_BINDINGS_H__ disables Otto's glibc symbol wrapper (as for GDB).
    # No comma in pkgversion: bfd/Makefile.in substitutes it with sed "s,...,".
    [ -f Makefile ] || \
    "${src}/configure" \
        --target="${TARGET}" \
        --prefix="${INSTALL_DIR}" \
        --with-sysroot="${THO_SYSROOT}" \
        --enable-targets="x86_64-pc-linux-gnu,m68k-atari-mint" \
        --with-pkgversion="GNU Binutils for MiNT ELF th-otto 68b2125" \
        --disable-gdb --disable-gdbserver --disable-sim \
        --disable-gprof --disable-gprofng \
        --disable-nls --disable-werror \
        CFLAGS="-O2 -D__LIBC_CUSTOM_BINDINGS_H__" \
        CXXFLAGS="-O2 -D__LIBC_CUSTOM_BINDINGS_H__"

    make -j$(nproc) all-binutils all-gas all-ld
    make install-strip-binutils install-strip-gas install-strip-ld

    # The tooldir gets hard links or copies of as/ld/...; Docker's COPY --from turns them into
    # full copies (+16 MB). Symlinks as in Otto's package: tooldir/bin/x -> ../../bin/TARGET-x.
    local f n
    for f in "${INSTALL_DIR}/${TARGET}/bin/"*; do
        n=$(basename "$f")
        if [ -f "${INSTALL_DIR}/bin/${TARGET}-${n}" ]; then ln -sfn "../../bin/${TARGET}-${n}" "$f"; fi
    done
    "${INSTALL_DIR}/${TARGET}/bin/as" --version | head -1

    "${INSTALL_DIR}/bin/${TARGET}-ld" --version | head -1
    log "binutils installed in ${INSTALL_DIR}/bin"
}

build_gdb() {
    log "STEP 7/7: building GDB ${GDB_BRANCH} from source"

    extract_binutils_src
    local src_parent="${BUILD_DIR}/gdb-src"

    local bld="${BUILD_DIR}/gdb-build"
    mkdir -p "${bld}"
    cd "${bld}"

    [ -f Makefile ] || \
    "${src_parent}/${GDB_SRC_DIR}/configure" \
        --host=x86_64-pc-linux-gnu \
        --target="${TARGET}" \
        --enable-targets="x86_64-pc-linux-gnu,m68k-atari-mint" \
        --prefix="${INSTALL_DIR}" \
        --with-sysroot="${THO_SYSROOT}" \
        --with-gdb-datadir="${INSTALL_DIR}/share/gdb" \
        --without-expat \
        --without-libunwind-ia64 \
        --without-lzma \
        --without-babeltrace \
        --without-intel-pt \
        --without-xxhash \
        --without-python \
        --without-python-libdir \
        --without-debuginfod \
        --without-curses \
        --without-guile \
        --without-amd-dbgapi \
        --disable-source-highlight \
        --disable-threading \
        --disable-tui \
        --disable-binutils \
        --disable-gas \
        --disable-gold \
        --disable-ld \
        --disable-sim \
        --disable-gprof \
        --disable-werror \
        --without-system-readline \
        CFLAGS="-O2 -D__LIBC_CUSTOM_BINDINGS_H__" \
        CXXFLAGS="-O2 -D__LIBC_CUSTOM_BINDINGS_H__" \
        LDFLAGS="-s"

    make -j$(nproc) all-gdb
    make install-gdb

    [ -f gdb/gdb-add-index ] && \
        install -m 755 gdb/gdb-add-index \
            "${INSTALL_DIR}/bin/${TARGET}-gdb-add-index"

    log "GDB installed in ${INSTALL_DIR}/bin/${TARGET}-gdb"
}

clean_obj() {
    log "Removing build objects in ${BUILD_DIR}"
    rm -rf "${BUILD_DIR}"
    log "Done"
}

STEP="${1:-all}"

case "${STEP}" in
    all)
        check_deps
        download_sources
        install_toolchain
        build_binutils
        build_hatari
        build_mintlib
        # After MiNTLib (built by GCC 15): GCC 16's libgcc needs its headers in the sysroot.
        # gemlib, libcmini and everything built in the image then use GCC 16.
        [ "${GCC16}" = 1 ] && build_gcc16
        build_gemlib
        build_libcmini
        build_gdb
        log "Toolchain ready in ${INSTALL_DIR}  [total time: $(elapsed)]"
        ;;
    download)           download_sources ;;
    install-toolchain)  check_deps; download_sources; install_toolchain ;;
    mintlib)            check_deps; download_sources; build_mintlib ;;
    hatari)             check_deps; download_sources; build_hatari ;;
    gemlib)             check_deps; download_sources; build_gemlib ;;
    libcmini)           check_deps; download_sources; build_libcmini ;;
    gdb)                check_deps; download_sources; build_gdb ;;
    binutils)           check_deps; download_sources; build_binutils ;;
    gcc16)              check_deps; download_sources; build_gcc16 ;;
    clean-obj)          clean_obj ;;
    *)
        die "Unknown step: ${STEP}. Use: all | download | install-toolchain | binutils | mintlib | gcc16 | gemlib | libcmini | gdb | clean-obj"
        ;;
esac
