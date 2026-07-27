# Keep the builder and runner on the *same* Python version: the venv copied
# out of the builder hard-codes lib/python3.12/site-packages and a python
# symlink, neither of which resolves on a different minor version.
FROM python:3.12.13-slim AS builder

ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    && rm -rf /var/lib/apt/lists/*

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

# The build needs the package sources and the readme referenced by
# pyproject.toml's ``readme = "README.md"``, not just pyproject.toml.
COPY pyproject.toml README.md ./
COPY ./harmonie ./harmonie

# setuptools-scm derives the version from git, which isn't in the build
# context. Without an override it falls back to 0.0.0; pass e.g.
# ``--build-arg VERSION=$(git describe --tags --dirty)`` to stamp a real one.
ARG VERSION=""
ENV SETUPTOOLS_SCM_PRETEND_VERSION=${VERSION}

# ``--pre`` is required: essentia-tensorflow only publishes pre-releases
# (2.1b6.devN), so a plain ``pip install .`` fails to resolve it.
RUN pip install --upgrade pip \
    && pip install --pre . --no-cache-dir

FROM python:3.12.13-slim AS runner

WORKDIR /app

# Essentia's TensorFlow bits link against libgomp, which isn't in -slim.
RUN apt-get update && apt-get install -y --no-install-recommends \
    libgomp1 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=builder /opt/venv /opt/venv

ENV PATH="/opt/venv/bin:$PATH"
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

# Default data dir lives outside the app so it can be mounted as a volume;
# without this it would land in ~/.local/share/harmonie inside the container.
ENV HARMONIE_DATA_DIR=/data

# Conventional mount point for the music library. This is a container-internal
# path, so it's a property of the image rather than of any one deployment —
# mount the host library at /music. Override (comma-separated) to scan
# several mounts.
ENV HARMONIE_LIBRARIES=/music

# The Essentia model cache (features.py) resolves via platformdirs, i.e.
# ~/.cache/harmonie — which is *inside* the container and would re-download
# the models on every recreate. Point XDG_CACHE_HOME at the volume instead.
ENV XDG_CACHE_HOME=/data/cache

RUN useradd --create-home --uid 10001 harmonie \
    && mkdir -p /data \
    && chown harmonie:harmonie /data

COPY docker-entrypoint.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

# Deliberately no `USER harmonie`: the entrypoint starts as root so it can
# apply PUID/PGID, then drops to the harmonie account via setpriv. Passing
# `--user`/compose `user:` still works — the entrypoint detects it and skips
# straight to exec, so the container never gains root in that case.
ENTRYPOINT ["docker-entrypoint.sh"]

VOLUME ["/data"]

EXPOSE 8842

# /health is on the public router — no API key needed even when one is set.
# curl isn't in -slim, so probe with the interpreter we already have.
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8842/health', timeout=4).status == 200 else 1)"

CMD ["harmonie", "serve"]
