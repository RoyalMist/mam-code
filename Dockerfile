FROM ubuntu:resolute
ARG DEBIAN_FRONTEND=noninteractive
ENV SHELL=/bin/bash
ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8
ENV ERL_AFLAGS="-proto_dist inet6_tcp"

WORKDIR /app
RUN apt-get update -y && \
    apt-get upgrade -y && \
    apt-get install --no-install-recommends -y \
    bash \
    libstdc++6 \
    openssl \
    libncurses6 \
    locales \
    ca-certificates && \
    apt-get autoremove -y && \
    apt-get clean && \
    rm -f /var/lib/apt/lists/*_* && \
    rm -f /usr/bin/pebble && \
    sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && \
    locale-gen && \
    chown -R nobody:nogroup /app
COPY --chown=nobody:root _build/prod/rel/mam_code /app
RUN chmod +x /app/bin/*
USER nobody
EXPOSE 4000
HEALTHCHECK --interval=30s --timeout=10s --start-period=40s --retries=3 CMD curl -f http://localhost:4000/ || exit 1
CMD ["/app/bin/server"]
