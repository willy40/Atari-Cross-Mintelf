FROM debian:bookworm-slim AS builder
ENV DEBIAN_FRONTEND=noninteractive

# Dependencies for MiNTLib, libcmini and GDB builds; libmpc-dev / libzstd-dev / patch for
# GCC 16 built from source (binutils still come as the pre-built tho-otto package).
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential bison flex texinfo patch \
    libgmp-dev libmpfr-dev libmpc-dev libzstd-dev \
    xz-utils curl ca-certificates \
    git cmake \
    libsdl2-dev libpng-dev \
    && rm -rf /var/lib/apt/lists/*

COPY scripts/build-tho-otto.sh /build/
# Vendored archives (tho-otto binaries + pinned library sources) with SHA256SUMS:
# dl() skips files that already exist, so the build does not depend on tho-otto.de.
COPY scripts/sources/ /build/sources/

ENV INSTALL_DIR=/opt/cross-mint \
    SOURCES_DIR=/build/sources \
    BUILD_DIR=/build/obj \
    JOBS=4

# 1 = GCC 16.2 from source (Otto's mintelf patch) replaces the pre-built GCC 15.2.
ARG GCC16=1
ENV GCC16=${GCC16}

RUN chmod +x /build/build-tho-otto.sh && /build/build-tho-otto.sh all
# m68k archives need the cross strip: host strip cannot read them and exits 0 anyway.
RUN find /opt/cross-mint/bin      -type f | xargs strip --strip-unneeded 2>/dev/null || true && \
    find /opt/cross-mint/lib64    -type f | xargs strip --strip-unneeded 2>/dev/null || true && \
    find /opt/cross-mint/lib/gcc  -type f -name "*.a" | xargs /opt/cross-mint/bin/m68k-atari-mintelf-strip --strip-debug 2>/dev/null || true && \
    find /opt/cross-mint/libcmini -type f -name "*.a" | xargs /opt/cross-mint/bin/m68k-atari-mintelf-strip --strip-debug 2>/dev/null || true && \
    find /opt/cross-mint/m68k-atari-mintelf/sys-root/usr/lib -type f -name "*.a" \
         ! -name "libgem*" ! -name "libmt_gem*" | xargs /opt/cross-mint/bin/m68k-atari-mintelf-strip --strip-debug 2>/dev/null || true && \
    rm -rf /opt/cross-mint/share/info \
           /opt/cross-mint/share/man

FROM debian:bookworm-slim
ENV DEBIAN_FRONTEND=noninteractive

# Runtime libraries required by the tho-otto pre-built GCC/binutils.
RUN apt-get update && apt-get install -y --no-install-recommends \
    make git \
    openssh-client \
    ca-certificates \
    libmpc3 libmpfr6 libgmp10 \
    libzstd1 zlib1g \
    libsdl2-2.0-0 libpng16-16 libudev1 libx11-6 \
    # Native host compiler for x86 tools and tests (mkcart, Musashi harness).
    gcc libc6-dev \
    dosfstools mtools python3 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=builder /opt/cross-mint /opt/cross-mint
COPY --from=builder /opt/hatari /opt/hatari
COPY --from=builder /build/obj/gemlib-master /opt/gemlib-src

# Local support files (TOS image, config, …)
COPY hatari/* /opt/hatari/
RUN chmod +x /opt/hatari/hatari
# m68k-atari-mintelf/bin holds unprefixed gcc/as/ld that would shadow the native host
# gcc; every tool there also exists prefixed in /opt/cross-mint/bin.
ENV PATH="/opt/cross-mint/bin:$PATH"
ENV ATARIST_TOOLS="/opt/cross-mint/bin;/opt/cross-mint/m68k-atari-mintelf/bin"
RUN useradd -m -u 1000 -s /bin/bash developer
USER developer

WORKDIR /workspace
