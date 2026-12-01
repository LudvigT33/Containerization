# syntax=docker/dockerfile:1.7

# Frozen by the semester version manifest. Students may override this build
# argument only with another instructor-approved digest.
ARG PYTHON_IMAGE=python:3.12-slim@sha256:44ff437bba879d4941b710a369a8f19266aea34b29002807f0c487fabc9eec9b

FROM ${PYTHON_IMAGE} AS builder

ENV PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_NO_CACHE_DIR=1 \
    PYTHONDONTWRITEBYTECODE=1
WORKDIR /build
COPY requirements.txt ./

RUN pip install --require-hashes --prefix=/install -r requirements.txt

FROM ${PYTHON_IMAGE} AS runtime

RUN apt-get update -o APT::Update::Error-Mode=any \
    && apt-get install -y --only-upgrade --no-install-recommends \
        apt=3.0.4 \
        libapt-pkg7.0=3.0.4 \
        libpcre2-8-0=10.46-1~deb13u3 \
        libssl3t64=3.5.9-1~deb13u1 \
        libzstd1=1.5.7+dfsg-1+deb13u1 \
        openssl=3.5.9-1~deb13u1 \
        openssl-provider-legacy=3.5.9-1~deb13u1 \
        zlib1g=1:1.3.dfsg+really1.3.1-1+deb13u1 \
    && rm -rf /var/lib/apt/lists/*

ARG APP_VERSION
ARG GIT_SHA
ARG SOURCE_URL

LABEL org.opencontainers.image.version="${APP_VERSION}" \
      org.opencontainers.image.revision="${GIT_SHA}" \
      org.opencontainers.image.source="${SOURCE_URL}"

ENV APP_VERSION="${APP_VERSION}" \
    GIT_SHA="${GIT_SHA}" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

COPY --from=builder /install /usr/local

WORKDIR /app
COPY app/ ./app/
COPY gunicorn.conf.py ./
COPY wsgi.py ./

RUN groupadd -g 10001 appgroup && \
    useradd -u 10001 -g appgroup -m appuser

USER 10001:10001

EXPOSE 8000

STOPSIGNAL SIGTERM

HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz', timeout=2)"

CMD ["gunicorn", "--config", "gunicorn.conf.py", "wsgi:application"]
