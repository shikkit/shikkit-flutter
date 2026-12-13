# Multi-stage AOT image for the reference backend.
# Build context is this directory:
#   docker build -t shikkit-reference-backend reference_backend
# No provider key, JWT secret, or other credential is copied or defaulted.

FROM dart:3.11.0 AS build

WORKDIR /app

COPY pubspec.yaml ./
COPY lib ./lib
COPY bin ./bin

# This package is a pub workspace member. The server does not import other
# workspace packages, and shikkit_core is a test-only dev dependency, so
# the image resolves its own dependencies and compiles bin/server.dart.
RUN sed -i \
      -e '/^resolution: workspace$/d' \
      -e '/shikkit_core/d' \
      pubspec.yaml \
 && dart pub get \
 && mkdir -p /out \
 && dart compile exe bin/server.dart -o /out/server \
 && useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin app

FROM scratch

COPY --from=build /runtime/ /
COPY --from=build /etc/passwd /etc/passwd
COPY --from=build /out/server /server

USER 10001

EXPOSE 8080

ENTRYPOINT ["/server"]
