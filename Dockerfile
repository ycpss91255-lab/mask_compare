ARG BASE_IMAGE="ubuntu:24.04"
ARG TEST_TOOLS_IMAGE
ARG RUNTIME_IMAGE="ros:humble-ros-core"

# hadolint ignore=DL3006
FROM ${BASE_IMAGE} AS sys

ARG TZ="Asia/Taipei"
ARG APT_MIRROR_UBUNTU="tw.archive.ubuntu.com"
ARG DEBIAN_FRONTEND=noninteractive
ARG BASE_IMAGE
ARG BASE_IMAGE_DIGEST=""

SHELL ["/bin/bash", "-x", "-euo", "pipefail", "-c"]

COPY --chmod=0755 .base/dist/script/docker/build/apt-retry.sh /usr/local/libexec/base/apt-retry.sh
COPY .base/dist/script/docker/build/80-base-retries /etc/apt/apt.conf.d/80-base-retries

RUN sed -i "s@archive.ubuntu.com@${APT_MIRROR_UBUNTU}@g" /etc/apt/sources.list || true; \
    /usr/local/libexec/base/apt-retry.sh 4 15 -- apt-get install -y --no-install-recommends \
        tzdata \
        locales \
        && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/* && \
    sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen && \
    locale-gen && \
    update-locale LANG="en_US.UTF-8" && \
    ln -snf /usr/share/zoneinfo/"${TZ}" /etc/localtime && echo "${TZ}" > /etc/timezone && \
    mkdir -p /usr/local/share/base && \
    _ref_digest=""; \
    case "${BASE_IMAGE}" in \
      *@sha256:*) _ref_digest="sha256:${BASE_IMAGE##*@sha256:}" ;; \
    esac; \
    { \
      echo "base_image_ref=${BASE_IMAGE}"; \
      if [ -n "${_ref_digest}" ]; then \
        echo "base_image_pin=digest"; \
      else \
        echo "base_image_pin=none"; \
      fi; \
      echo "base_image_digest=${BASE_IMAGE_DIGEST}"; \
      sed -n 's/^PRETTY_NAME=/base_os=/p' /etc/os-release; \
    } > /usr/local/share/base/base-image.env && \
    dpkg-query -W > /usr/local/share/base/packages.txt

LABEL org.opencontainers.image.base.name="${BASE_IMAGE}" \
      org.opencontainers.image.base.digest="${BASE_IMAGE_DIGEST}"

ENV LC_ALL="en_US.UTF-8"
ENV LANG="en_US.UTF-8"
ENV LANGUAGE="en_US:en"
ENV TZ="${TZ}"

FROM sys AS interfaces

SHELL ["/bin/bash", "-x", "-euo", "pipefail", "-c"]

COPY interfaces.repos /tmp/interfaces/interfaces.repos
RUN mkdir -p /tmp/interfaces/src /opt/interfaces && \
    vcs import --shallow --input /tmp/interfaces/interfaces.repos /tmp/interfaces/src && \
    set +u && source "/opt/ros/${ROS_DISTRO}/setup.bash" && set -u && \
    find /tmp/interfaces/src -name package.xml -printf '%h\n' | sort | \
    COLCON_LOG_PATH=/tmp/interfaces/log xargs colcon build \
        --packages-up-to vision_interfaces pipeline_scheduler_msgs \
        --build-base /tmp/interfaces/build \
        --install-base /opt/interfaces/install \
        --event-handlers console_direct+ \
        --paths && \
    rm -rf /tmp/interfaces

FROM sys AS devel-base

ARG DEBIAN_FRONTEND=noninteractive

SHELL ["/bin/bash", "-x", "-euo", "pipefail", "-c"]

COPY --from=interfaces /opt/interfaces/install /opt/interfaces/install

ARG USER_NAME="user"
ARG USER_GID=1000
ARG USER_UID=1000
ARG USER_GROUP="user"
RUN if getent group "${USER_GID}" >/dev/null; then \
        groupmod -n "${USER_GROUP}" "$(getent group "${USER_GID}" | cut -d: -f1)"; \
    else \
        groupadd -g "${USER_GID}" "${USER_GROUP}"; \
    fi && \
    if getent passwd "${USER_UID}" >/dev/null; then \
        usermod -l "${USER_NAME}" -d "/home/${USER_NAME}" -m \
            "$(getent passwd "${USER_UID}" | cut -d: -f1)"; \
    else \
        useradd -m -l -s /bin/bash -u "${USER_UID}" -g "${USER_GID}" "${USER_NAME}"; \
    fi && \
    echo "${USER_NAME} ALL=(ALL) NOPASSWD:ALL" >> /etc/sudoers

RUN /usr/local/libexec/base/apt-retry.sh 4 15 -- apt-get install -y --no-install-recommends \
        -o Dpkg::Options::="--force-confdef" \
        -o Dpkg::Options::="--force-confold" \
        sudo \
        ca-certificates \
        git \
        vim \
        tmux \
        terminator \
        curl \
        wget \
        && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/* && \
    dpkg-query -W > /usr/local/share/base/packages.txt

FROM devel-base AS devel

ARG USER="${USER_NAME}"
ARG GROUP="${USER_GROUP}"
ARG ENTRYPOINT_FILE="script/entrypoint.sh"
ARG CONFIG_DIR="/tmp/config"
ARG CONFIG_SRC="config"

COPY --chmod=0755 "./${ENTRYPOINT_FILE}" "/entrypoint.sh"
COPY --chmod=0755 .base/dist/script/docker/runtime/ /usr/local/lib/base/
COPY --chown="${USER}":"${GROUP}" --chmod=0755 .base/dist/config "${CONFIG_DIR}"
COPY --chown="${USER}":"${GROUP}" --chmod=0755 "${CONFIG_SRC}" "${CONFIG_DIR}"

COPY Cargo.toml Cargo.lock /tmp/cargo-fetch/
COPY core/Cargo.toml /tmp/cargo-fetch/core/
COPY ros/Cargo.toml /tmp/cargo-fetch/ros/
RUN mkdir -p /tmp/cargo-fetch/core/src /tmp/cargo-fetch/ros/src/bin && \
    touch /tmp/cargo-fetch/core/src/lib.rs /tmp/cargo-fetch/ros/src/lib.rs /tmp/cargo-fetch/ros/src/main.rs \
          /tmp/cargo-fetch/ros/src/bin/node_ready.rs && \
    cargo fetch --locked --manifest-path /tmp/cargo-fetch/Cargo.toml && \
    cargo generate-lockfile --manifest-path /tmp/cargo-fetch/Cargo.toml && \
    rm -rf /tmp/cargo-fetch && \
    chmod -R a+rwX "${CARGO_HOME}/registry" "${CARGO_HOME}/git"

USER "${USER}"

ENV HOME="/home/${USER_NAME}"

RUN cat "${CONFIG_DIR}"/shell/bashrc >> "${HOME}/.bashrc" && \
    chown "${USER}":"${GROUP}" "${HOME}/.bashrc" && \
    mkdir -p "${HOME}/.bashrc.d" && \
    cp -n "${CONFIG_DIR}"/shell/bashrc.d/*.sh "${HOME}/.bashrc.d/" 2>/dev/null || true && \
    chown -R "${USER}":"${GROUP}" "${HOME}/.bashrc.d" && \
    "${CONFIG_DIR}"/shell/terminator/setup.sh && \
    "${CONFIG_DIR}"/shell/tmux/setup.sh && \
    sudo rm -rf "${CONFIG_DIR}"

WORKDIR "${HOME}/work"

EXPOSE 22

ENTRYPOINT ["/usr/local/lib/base/entrypoint.sh"]
CMD ["bash"]

# hadolint ignore=DL3006
FROM ${TEST_TOOLS_IMAGE} AS test-tools-stage

FROM devel AS devel-test

# hadolint ignore=DL3066
USER root

RUN /usr/local/libexec/base/apt-retry.sh 4 15 -- apt-get install -y --no-install-recommends \
        python3-jsonschema \
        && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/* && \
    dpkg-query -W > /usr/local/share/base/packages.txt

COPY --from=test-tools-stage /usr/local/bin/shellcheck /usr/local/bin/shellcheck
COPY --from=test-tools-stage /usr/local/bin/hadolint /usr/local/bin/hadolint

COPY .hadolint.yaml /lint/.hadolint.yaml
COPY Dockerfile /lint/Dockerfile
COPY script/*.sh /lint/
COPY .base/dist/script/docker/lib /lint/lib
COPY .base/dist/script/docker/wrapper /lint/wrapper
RUN shellcheck -S warning /lint/wrapper/*.sh /lint/lib/*.sh
WORKDIR /lint
RUN hadolint Dockerfile

COPY --from=test-tools-stage /opt/bats /opt/bats
COPY --from=test-tools-stage /usr/lib/bats /usr/lib/bats
RUN ln -sf /opt/bats/bin/bats /usr/local/bin/bats

ENV BATS_LIB_PATH="/usr/lib/bats"

COPY .base/dist/test/bats/smoke/shared/     /smoke_test/
COPY .base/dist/test/bats/smoke/devel-test/ /smoke_test/
COPY test/bats/smoke/shared/                /smoke_test/
COPY test/bats/smoke/devel-test/            /smoke_test/

ARG USER
USER "${USER}"

RUN bats /smoke_test/

FROM interfaces AS builder

SHELL ["/bin/bash", "-x", "-euo", "pipefail", "-c"]

WORKDIR /build_ws
COPY Cargo.toml Cargo.lock src/
COPY core/ src/core/
COPY ros/ src/ros/
COPY config/ src/config/
COPY schema/ src/schema/
COPY launch/ src/launch/

RUN set +u && \
    . "/opt/ros/${ROS_DISTRO}/setup.bash" && \
    . /opt/interfaces/install/setup.bash && \
    set -u && \
    colcon build --base-paths src/ros \
        --install-base /opt/app/install \
        --cargo-args --release && \
    find /opt/app/install -type d -path '*/share/*/rust' -prune -exec rm -rf {} +

RUN awk '/^pub mod / {print $3}' build/*/release/build/ros-env-*/out/interfaces.rs | sort -u > /ros-env-packages

# hadolint ignore=DL3006
FROM ${RUNTIME_IMAGE} AS runtime

ARG DEBIAN_FRONTEND=noninteractive

COPY --chmod=0755 .base/dist/script/docker/build/apt-retry.sh /usr/local/libexec/base/apt-retry.sh
COPY .base/dist/script/docker/build/80-base-retries /etc/apt/apt.conf.d/80-base-retries
RUN /usr/local/libexec/base/apt-retry.sh 4 15 -- apt-get install -y --no-install-recommends \
        "ros-${ROS_DISTRO}-tf2-msgs" \
        "ros-${ROS_DISTRO}-rosbag2-interfaces" \
        && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

COPY --from=builder /opt/interfaces/install /opt/interfaces/install
COPY --from=builder /opt/app/install /opt/app/install
COPY --chmod=0755 script/entrypoint.sh /entrypoint.sh
COPY --chmod=0755 .base/dist/script/docker/runtime/ /usr/local/lib/base/

ENTRYPOINT ["/usr/local/lib/base/entrypoint.sh"]
CMD ["bash"]

FROM runtime AS runtime-test

COPY --from=test-tools-stage /opt/bats /opt/bats
COPY --from=test-tools-stage /usr/lib/bats /usr/lib/bats
RUN ln -sf /opt/bats/bin/bats /usr/local/bin/bats

ENV BATS_LIB_PATH="/usr/lib/bats"

COPY .base/dist/test/bats/smoke/shared/       /smoke_test/
COPY .base/dist/test/bats/smoke/runtime-test/ /smoke_test/
COPY test/bats/smoke/shared/                  /smoke_test/
COPY test/bats/smoke/runtime-test/            /smoke_test/
COPY test/package_names.sh                    /smoke_test/
COPY --from=builder /ros-env-packages          /smoke_test/

RUN bats /smoke_test/
