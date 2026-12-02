# syntax=docker/dockerfile:1
# NovaBank web (React) - production image
#
# Stage 1 "build": Node + Vite compile src/ into static files in dist/.
# Stage 2 "runtime": Nginx serves ONLY dist/. No Node, no Vite, no source code,
# no node_modules in the final image.

# $BUILDPLATFORM: the build stage always runs on the CI machine's own CPU type.
# The output (HTML/JS/CSS) is the same for ARM and x86, so no slow emulation is needed.
FROM --platform=$BUILDPLATFORM node:22-alpine AS build
WORKDIR /src
# Lockfile first: "npm ci" installs exactly the locked versions, and this layer
# is cached until package.json / package-lock.json change.
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY index.html vite.config.js ./
COPY src ./src
RUN npm run build


# Official Nginx variant that runs as a non-root user (uid 101) on port 8080.
FROM nginxinc/nginx-unprivileged:1.28-alpine AS runtime
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /src/dist /usr/share/nginx/html
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:8080/ || exit 1
