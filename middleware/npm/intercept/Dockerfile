FROM openziti/ziti-cli:2.0.9@sha256:2f4f6fb927c1152c10591f0e5473d8e32abb401acd8fc5b6519ccc1a35d408ab AS ziti
FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates iproute2 iptables curl && rm -rf /var/lib/apt/lists/*
COPY --from=ziti /usr/local/bin/ziti /usr/local/bin/ziti
COPY gateway.sh route.sh /usr/local/bin/
RUN chmod 0555 /usr/local/bin/gateway.sh /usr/local/bin/route.sh
