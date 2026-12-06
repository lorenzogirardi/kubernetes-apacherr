# Apache httpd (reverse proxy) on the lg-base distroless image: no shell, no package manager, runs as uid 65532.
# Same pattern as the pytbak "nettools" stage: Debian (same release as the base) installs the software, only its
# files and the shared libraries `ldd` lists are copied onto lg-base. Libraries the base already carries are not
# copied: a fix there comes from a new lg-base, not from this repository.
ARG BASE_IMAGE=lgirardi/lg-base:20261129
ARG DEBIAN_TAG=trixie-20261104-slim

FROM ${BASE_IMAGE} AS base

FROM debian:${DEBIAN_TAG} AS build
ARG TARGETARCH
# mod_datadog: https://github.com/DataDog/httpd-datadog (x86_64 only; sha256 pinned, changes only with a version bump)
ARG DD_VERSION=v1.2.0
ARG DD_SHA256=3fa48af7e3fba3a9fb04796d7f36f04f4895d492018a0937e4eb672bc81f582c
ENV DEBIAN_FRONTEND=noninteractive
COPY --from=base /etc/passwd /etc/group /base/
COPY httpd.conf index.html /build/
RUN set -eu \
 && apt-get update -qq && apt-get -y -qq upgrade \
 && apt-get -y -qq install --no-install-recommends apache2-bin media-types ca-certificates curl unzip \
 && R=/out/usr/local/apache2 && mkdir -p $R/modules $R/conf $R/htdocs $R/logs /out/usr/sbin /out/etc /out/tmp \
 && cp -a /usr/sbin/apache2 /out/usr/sbin/httpd \
 && cp /etc/mime.types $R/conf/mime.types \
 && cp /build/index.html $R/htdocs/index.html && chmod 644 $R/htdocs/index.html \
 && mkdir -p $R/conf/custom \
 # mod_datadog (amd64 only): a third-party binary, loaded only where it exists
 && if [ "$TARGETARCH" = "amd64" ]; then \
      curl -fsSL -o /tmp/dd.zip "https://github.com/DataDog/httpd-datadog/releases/download/${DD_VERSION}/mod_datadog_artifact.zip" \
      && if [ -n "$DD_SHA256" ]; then echo "$DD_SHA256  /tmp/dd.zip" | sha256sum -c -; fi \
      && unzip -q /tmp/dd.zip -d /tmp/dd && install -m 755 /tmp/dd/mod_datadog.so $R/modules/mod_datadog.so; \
    fi \
 # every LoadModule whose .so exists in the Debian package (or was added above) stays; the rest are built into
 # the Debian binary (log_config, version, unixd) or not shipped (datadog on arm64) and are commented out
 && awk -v m=/usr/lib/apache2/modules -v r=$R/modules '/^LoadModule/ { f=$3; sub(/.*\//,"",f); if (system("test -e " m "/" f " || test -e " r "/" f)!=0) $0="#" $0 } {print}' /build/httpd.conf > $R/conf/httpd.conf \
 && for m in $(awk '/^LoadModule/ {f=$3; sub(/.*\//,"",f); print f}' $R/conf/httpd.conf) mod_rewrite.so; do \
      [ -e /usr/lib/apache2/modules/$m ] && cp /usr/lib/apache2/modules/$m $R/modules/$m || true; done \
 && /usr/sbin/apache2 -v | head -1 \
 && { cat /base/passwd; } > /out/etc/passwd && cat /base/group > /out/etc/group \
 && chown -R 65532:65532 $R/logs /out/tmp && chmod 1777 /out/tmp \
 && for b in /out/usr/sbin/httpd $R/modules/*.so; do ldd "$b" 2>/dev/null | awk '$3 ~ /^\// {print $3}'; done | sort -u > /tmp/libs \
 && : > /tmp/pkgs && while read -r lib; do \
      pkg="$(dpkg -S "$(readlink -f "$lib")" | cut -d: -f1 | head -n1)"; \
      case " libc6 libgcc-s1 libstdc++6 zlib1g libssl3t64 libzstd1 " in *" $pkg "*) continue ;; esac; \
      d="/out$(readlink -f "$(dirname "$lib")")"; mkdir -p "$d"; cp -L "$lib" "$d/$(basename "$lib")"; echo "$pkg" >> /tmp/pkgs; \
    done < /tmp/libs \
 # package records (/var/lib/dpkg/status.d) so Trivy and SBOM tools see what was copied
 && mkdir -p /out/var/lib/dpkg/status.d \
 && for pkg in apache2-bin media-types $(sort -u /tmp/pkgs); do dpkg-query -s "$pkg" > "/out/var/lib/dpkg/status.d/$pkg"; done \
 && echo "extra libraries:" && sort -u /tmp/pkgs

FROM ${BASE_IMAGE}
LABEL org.opencontainers.image.title="apacherr" \
      org.opencontainers.image.description="Apache httpd reverse proxy on the lg-base distroless image" \
      org.opencontainers.image.source="https://github.com/lorenzogirardi/kubernetes-apacherr" \
      org.opencontainers.image.base.name="lgirardi/lg-base"
COPY --from=build /out/ /
EXPOSE 8080/tcp
# base image already sets USER 65532:65532
WORKDIR /usr/local/apache2
ENTRYPOINT ["/usr/sbin/httpd", "-f", "/usr/local/apache2/conf/httpd.conf", "-D", "FOREGROUND"]
