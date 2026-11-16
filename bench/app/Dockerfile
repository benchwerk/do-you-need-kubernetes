# The workload image. Built once by bench/setup/build_images.sh; the same image (by digest) runs on every setup.
# PYTHON_IMAGE is passed as a digest by the build script, so the base is pinned.
ARG PYTHON_IMAGE=python:3.13-slim
FROM ${PYTHON_IMAGE}
ARG PSYCOPG_VERSION=3.2.12
RUN pip install --no-cache-dir "psycopg[binary]==${PSYCOPG_VERSION}"
COPY app.py /app/app.py
ARG APP_VERSION=v1
ENV APP_VERSION=${APP_VERSION} PYTHONUNBUFFERED=1
EXPOSE 8080
# exec form: SIGTERM reaches the app (PID 1), not a shell
CMD ["python", "/app/app.py"]
