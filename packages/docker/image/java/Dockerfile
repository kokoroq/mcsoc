##################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
#            Shared runtime image for Java Edition
#
# This image contains ONLY the runtime (OS + JRE + tmux + helper
# scripts). It has no Minecraft data and nothing server specific,
# so one image is shared by every Java Edition container.
#
# Build (context = the parent "image" directory):
#   mcsoc image build java
#
# To update OS / Java: rebuild the image, then "mcsoc recreate ..."
##################################################################

ARG BASE_IMAGE=ubuntu:26.04
FROM ${BASE_IMAGE}

# Default time zone (override at runtime with the TZ variable)
ARG TZ=Asia/Tokyo
# Change here when a newer Java is required by a new Minecraft version
ARG JAVA_PACKAGE=openjdk-25-jre-headless

# uid/gid of the "mcsoc" service account of the host (passed by "mcsoc image build")
ARG MCSOC_UID=999
ARG MCSOC_GID=999

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    TZ=${TZ} \
    HOME=/home/mcsoc \
    MCSOC_EDITION=java \
    MCSOC_DATA_DIR=/opt/minecraft/java

RUN apt-get update \
 && apt-get install -y --no-install-recommends ${JAVA_PACKAGE} tmux tzdata procps ca-certificates \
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

WORKDIR /opt/minecraft/java
EXPOSE 25565/tcp
STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/local/bin/mcsoc-entrypoint"]
