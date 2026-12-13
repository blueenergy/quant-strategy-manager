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
# ta-lib 固定在 0.8.1：这是镜像现在跑着的版本，换 Python 基础镜像不该顺带换
# 原生库。0.8.2 丢了 cp39/cp310 的 wheel（pip 回落到 sdist，编译它需要
# ta-lib 的 C 头文件 —— 这个镜像里没有 ⇒ 构建失败，2026-10-16 实测）；
# 0.8.4 补回了 cp310–cp315，在 3.11 上能用。撤上界单独一轮做，和 ta-lib
# 版本升级一起。
# pandas 固定在 2.x：3.11 上 pip 会解析到 pandas 3.x，而 3.0 的 copy-on-write
# 与 dtype 语义变化是静默的 —— 实盘链路不能在这种改动里换 pandas 大版本。
# pandas 3 的迁移单独一轮做。
WORKDIR /app
COPY vnpy-live-trading/ /app/vnpy-live-trading/
WORKDIR /app/vnpy-live-trading
RUN pip install --no-cache-dir --prefix=/install -e . "ta-lib<0.8.2" "pandas<3"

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