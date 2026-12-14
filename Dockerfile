# Stage 1: Build all Python packages
FROM python:3.11-slim AS builder

WORKDIR /app

# Install build tools
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential \
    && rm -rf /var/lib/apt/lists/*

# 1. Install data-access-lib
COPY data-access-lib/ /app/data-access-lib/
WORKDIR /app/data-access-lib
RUN pip install --no-cache-dir --prefix=/install -e .

# 2. Install strategy-cores (framework-free strategy logic shared with the
# backtest shell). Dependency-free, so it installs in any order.
WORKDIR /app
COPY strategy-cores/ /app/strategy-cores/
WORKDIR /app/strategy-cores
RUN pip install --no-cache-dir --prefix=/install -e .

# 3. Install vnpy-live-trading
# vnpy 家族用 --no-deps 装：它的依赖闭包里有整套 Qt 桌面 GUI（pyside6、
# pyqtgraph、qdarkstyle、nbformat），无头服务一个模块都走不到 ——
# pyside6 只在 vnpy/trader/ui/ 和 vnpy/chart/widget.py 里被 import，
# 我们用的回测路径直接用 plotly。那套 Qt 是 650 MB，占镜像四成，
# 跨境推 ACR 会卡死（2026-12-13：推送 39 分钟无输出被超时 kill）。
# 真正要装的库写在 vnpy-live-trading/requirements-headless.txt，CI 用同一份，
# 于是 CI 测的就是镜像里那套栈。
# 里面的 pandas<3 和 ta-lib<0.8.2 是刻意的，理由见那个文件的头注释。
WORKDIR /app
COPY vnpy-live-trading/ /app/vnpy-live-trading/
WORKDIR /app/vnpy-live-trading
RUN pip install --no-cache-dir --prefix=/install --no-deps -e . \
        "vnpy>=4.5.0,<5" "vnpy-ctastrategy>=1.4.1,<2" "vnpy-sqlite>=1.1.3,<2" \
    && pip install --no-cache-dir --prefix=/install -r requirements-headless.txt

# 4. Install quant-strategy-manager
WORKDIR /app
COPY quant-strategy-manager/pyproject.toml quant-strategy-manager/README.md quant-strategy-manager/api_server.py quant-strategy-manager/simple_auth.py ./
COPY quant-strategy-manager/src ./src
RUN pip install --no-cache-dir --prefix=/install -e ".[api]"

# Stage 2: Runtime image (no build tools)
# Must match the builder's minor version: stage 1 installs into /usr/local and
# stage 2 copies it over, so a cp311 build in a cp310 image would not import.
FROM python:3.11-slim

WORKDIR /app

# Copy installed packages from builder
COPY --from=builder /install /usr/local

# Copy application source
COPY data-access-lib/ /app/data-access-lib/
COPY strategy-cores/ /app/strategy-cores/
COPY vnpy-live-trading/ /app/vnpy-live-trading/
COPY quant-strategy-manager/ /app/quant-strategy-manager/

# Install without dependencies (already satisfied from /usr/local)
WORKDIR /app/quant-strategy-manager
RUN pip install --no-cache-dir --no-deps -e .

# Create logs directory
RUN mkdir -p /app/logs

# Environment variables
ENV PYTHONUNBUFFERED=1
ENV API_PORT=5000

# Expose and run
EXPOSE 5000
CMD ["python", "api_server.py"]