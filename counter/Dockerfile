# The counter on Cloudflare's own runtime, for scripts/check.sh: in front of the test server,
# with an empty database that goes with the container.
FROM node:24-trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /counter
ENV WRANGLER_SEND_METRICS=false CI=1
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY . .
CMD npx wrangler d1 migrations apply packages-counter --local \
  && exec npx wrangler dev --local --ip 0.0.0.0 --port 80 --var "ORIGIN:$ORIGIN" --var "COUNTS_TOKEN:$COUNTS_TOKEN"
