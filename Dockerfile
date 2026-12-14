# Copyright 2025 Veloxpack.io
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Build the manager binary
# Go 1.27.5: fixes of net/http, mime/multipart and encoding/json (govulncheck)
FROM golang:1.27.5-alpine3.25@sha256:116c17d8c68fa18fe4d06e6701246279c4640780f2b45d91282fa33b3bc8e3b1 AS builder
ARG TARGETOS
ARG TARGETARCH
ARG RCLONE_BACKEND_MODE=all

WORKDIR /workspace
# Copy the Go Modules manifests
COPY go.mod go.mod
COPY go.sum go.sum

# cache deps before building and copying source so that we don't need to re-download as much
# and so that source changes don't invalidate our downloaded layer
# RUN go mod download

# Copy the go source
COPY cmd/rcloneplugin/ cmd/rcloneplugin
COPY pkg/ pkg/
COPY internal/ internal/
COPY vendor/ vendor/

# Extract version information for build flags
ARG GIT_COMMIT
ARG BUILD_DATE
ARG DRIVER_VERSION=latest

# Build
# the GOARCH has not a default value to allow the binary be built according to the host where the command
# was called. For example, if we call make docker-build in a local env which has the Apple Silicon M1 SO
# the docker BUILDPLATFORM arg will be linux/arm64 when for Apple x86 it will be linux/amd64. Therefore,
# by leaving it empty we can ensure that the container and binary shipped on it will have the same platform.
RUN RCLONE_VERSION=$(grep "github.com/rclone/rclone" go.mod | awk '{print $2}' | sed 's/v//') && \
    CGO_ENABLED=0 GOOS=${TARGETOS:-linux} GOARCH=${TARGETARCH} \
    go build -a \
    -ldflags="-X github.com/veloxpack/csi-driver-rclone/pkg/rclone.driverVersion=${DRIVER_VERSION} -X github.com/veloxpack/csi-driver-rclone/pkg/rclone.gitCommit=${GIT_COMMIT} -X github.com/veloxpack/csi-driver-rclone/pkg/rclone.buildDate=${BUILD_DATE} -X github.com/veloxpack/csi-driver-rclone/pkg/rclone.rcloneVersion=${RCLONE_VERSION} -s -w -extldflags '-static'" \
    -trimpath \
    -mod vendor \
    -tags "netgo ${RCLONE_BACKEND_MODE}" \
    -o rcloneplugin \
    cmd/rcloneplugin/main.go

# Alpine instead of debian-base:bookworm: the Debian base carries HIGH / CRITICAL CVEs without fixes (zlib, gzip,
# systemd, acl, ncurses, perl). The binary is static; the image needs only fusermount3 (fuse3), mount / umount for
# the bind mounts of k8s.io/mount-utils (busybox), CA certificates and time zones.
FROM alpine:3.25.0@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc
WORKDIR /

# Install required dependencies (upgrade: fixes published after the base image)
RUN apk upgrade --no-cache && apk add --no-cache ca-certificates fuse3 tzdata

# Enable allow_other for FUSE mounts
RUN printf '%s\n' \
    "# Allow rclone to use the --allow-other flag" \
    "user_allow_other" >> /etc/fuse.conf

COPY --from=builder /workspace/rcloneplugin .

ENTRYPOINT ["/rcloneplugin"]
