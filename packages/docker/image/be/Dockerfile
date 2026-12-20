##################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
#           Shared runtime image for Bedrock Edition
#
# This image contains ONLY the runtime (OS + libcurl + tmux +
# helper scripts). It has no Minecraft data and nothing server
# specific, so one image is shared by every Bedrock container.
#
# Build (context = the parent "image" directory):
#   mcsoc image build be
#
# To update the OS: rebuild the image, then "mcsoc recreate ..."
##################################################################

ARG BASE_IMAGE=ubuntu:26.04
FROM ${BASE_IMAGE}

# Default time zone (override at runtime with the TZ variable)
ARG TZ=Asia/Tokyo

# uid/gid of the "mcsoc" service account of the host (passed by "mcsoc image build")
ARG MCSOC_UID=999
ARG MCSOC_GID=999

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    TZ=${TZ} \
    HOME=/home/mcsoc \
    MCSOC_EDITION=be \
    MCSOC_DATA_DIR=/opt/minecraft/be

RUN apt-get update \
 && apt-get install -y --no-install-recommends tmux tzdata libcurl4 procps ca-certificates \
 && ln -sf /usr/share/zoneinfo/${TZ} /etc/localtime \
 && echo "${TZ}" > /etc/timezone \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p ${MCSOC_DATA_DIR}

COPY common/mcsoc-ctl     /usr/local/bin/mcsoc-ctl
COPY common/entrypoint.sh /usr/local/bin/mcsoc-entrypoint
COPY common/tmux.conf     /etc/tmux.conf
COPY common/setup-user.sh /tmp/setup-user.sh
RUN chmod 0755 /usr/local/bin/mcsoc-ctl /usr/local/bin/mcsoc-entrypoint \
 && sh /tmp/setup-user.sh ${MCSOC_UID} ${MCSOC_GID} \
 && rm -f /tmp/setup-user.sh \
 && chown mcsoc:mcsoc ${MCSOC_DATA_DIR}

# The server never runs as root: user "mcsoc", the same uid/gid as the host service account
LABEL mcsoc.uid="${MCSOC_UID}" mcsoc.gid="${MCSOC_GID}"
USER mcsoc

WORKDIR /opt/minecraft/be
EXPOSE 19132/udp
STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/local/bin/mcsoc-entrypoint"]
