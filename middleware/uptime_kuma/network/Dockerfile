FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979
RUN apt-get update && apt-get install -y --no-install-recommends bind9-dnsutils nftables && rm -rf /var/lib/apt/lists/*
COPY steer.sh /steer.sh
ENTRYPOINT ["/bin/sh", "/steer.sh", "run"]
