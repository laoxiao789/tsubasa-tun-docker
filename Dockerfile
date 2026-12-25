# syntax=docker/dockerfile:1.7

ARG ALPINE_VERSION=3.25

FROM --platform=$BUILDPLATFORM alpine:${ALPINE_VERSION} AS fetcher

ARG TARGETARCH
ARG TSUBASA_VERSION=latest
ARG TSUBASA_REPO=AFK-in-RL/tsubasa

RUN apk add --no-cache ca-certificates curl jq tar

WORKDIR /tmp/build

RUN set -eu; \
    ARCH="${TARGETARCH:-}"; \
    if [ -z "${ARCH}" ]; then \
        case "$(uname -m)" in \
            x86_64|amd64) ARCH="amd64" ;; \
            aarch64|arm64) ARCH="arm64" ;; \
            *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;; \
        esac; \
    fi; \
    case "${ARCH}" in \
        amd64|arm64) ;; \
        *) echo "Unsupported TARGETARCH: ${ARCH} (expected amd64 or arm64)" >&2; exit 1 ;; \
    esac; \
    if [ "${TSUBASA_VERSION}" = "latest" ] || [ -z "${TSUBASA_VERSION}" ]; then \
        TAG="$(curl -fsSL "https://api.github.com/repos/${TSUBASA_REPO}/releases/latest" | jq -r '.tag_name')"; \
    else \
        TAG="${TSUBASA_VERSION}"; \
    fi; \
    if [ -z "${TAG}" ] || [ "${TAG}" = "null" ]; then \
        echo "Failed to resolve tsubasa release tag" >&2; \
        exit 1; \
    fi; \
    VER_NUM="${TAG#v}"; \
    TAG="v${VER_NUM}"; \
    ARCHIVE="tsubasa-${VER_NUM}-linux-${ARCH}.tar.gz"; \
    SUMS="SHA256SUMS-${VER_NUM}"; \
    BASE_URL="https://github.com/${TSUBASA_REPO}/releases/download/${TAG}"; \
    echo "Downloading ${BASE_URL}/${ARCHIVE}"; \
    curl -fsSL -o "${ARCHIVE}" "${BASE_URL}/${ARCHIVE}"; \
    curl -fsSL -o "${SUMS}" "${BASE_URL}/${SUMS}"; \
    awk -v f="${ARCHIVE}" '$2 == f || $2 == "*"f { gsub(/^\*/, "", $2); print $1 "  " $2 }' "${SUMS}" > checksum.txt; \
    if [ ! -s checksum.txt ]; then \
        echo "Checksum entry not found for ${ARCHIVE} in ${SUMS}" >&2; \
        exit 1; \
    fi; \
    sha256sum -c checksum.txt; \
    tar -xzf "${ARCHIVE}"; \
    SRC_DIR="tsubasa-${VER_NUM}-linux-${ARCH}"; \
    mkdir -p /out/licenses; \
    install -m 0755 "${SRC_DIR}/tsubasa-tun" /out/tsubasa-tun; \
    install -m 0644 "${SRC_DIR}/LICENSE" /out/licenses/LICENSE; \
    install -m 0644 "${SRC_DIR}/NOTICE" /out/licenses/NOTICE; \
    install -m 0644 "${SRC_DIR}/THIRD-PARTY-LICENSES.txt" /out/licenses/THIRD-PARTY-LICENSES.txt; \
    printf '%s\n' "${TAG}" > /out/licenses/VERSION

FROM alpine:${ALPINE_VERSION}

ARG TSUBASA_REPO=AFK-in-RL/tsubasa

LABEL org.opencontainers.image.title="tsubasa-tun" \
      org.opencontainers.image.description="Docker image for tsubasa-tun configured entirely via environment variables" \
      org.opencontainers.image.url="https://github.com/${TSUBASA_REPO}" \
      org.opencontainers.image.licenses="PolyForm-Noncommercial-1.0.0"

# Full iproute2 is required (BusyBox ip lacks `-j` and `-batch`).
# iptables, iptables-legacy, and nftables cover gateway NAT and fake-TCP RST drop.
RUN apk add --no-cache \
        bash \
        ca-certificates \
        curl \
        iproute2 \
        iptables \
        iptables-legacy \
        nftables \
        tzdata \
    && mkdir -p /etc/tsubasa /run/tsubasa /usr/share/licenses/tsubasa

COPY --from=fetcher /out/tsubasa-tun /usr/local/bin/tsubasa-tun
COPY --from=fetcher /out/licenses/ /usr/share/licenses/tsubasa/
COPY entrypoint.sh /usr/local/bin/entrypoint.sh

RUN sed -i 's/\r$//' /usr/local/bin/entrypoint.sh \
    && chmod 0755 /usr/local/bin/tsubasa-tun /usr/local/bin/entrypoint.sh

STOPSIGNAL SIGTERM

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
