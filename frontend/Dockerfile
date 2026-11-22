# =============================================================================
# Stage 1: Сборка статического бандла React + TypeScript + Vite + TailwindCSS
# =============================================================================
FROM node:20-alpine3.20 AS builder

WORKDIR /app

COPY package.json package-lock.json* ./
RUN if [ -f package-lock.json ]; then \
        npm ci --no-audit --no-fund; \
    else \
        npm install --no-audit --no-fund; \
    fi

COPY . .

# Базовый URL API — относительный /api/v1 (проксируется через Nginx в том же origin)
ARG VITE_API_BASE_URL=/api/v1
ENV VITE_API_BASE_URL=${VITE_API_BASE_URL}

RUN npm run build

# =============================================================================
# Stage 2: Nginx для раздачи SPA и обратного проксирования /api -> backend:8000
# =============================================================================
FROM nginx:1.27-alpine AS runtime

RUN rm -f /etc/nginx/conf.d/default.conf
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=builder /app/dist /usr/share/nginx/html

EXPOSE 80

HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --retries=5 \
    CMD ["wget", "-qO-", "http://127.0.0.1/nginx-health"]

CMD ["nginx", "-g", "daemon off;"]
