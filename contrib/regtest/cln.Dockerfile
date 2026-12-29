# Second's own CLN image with the hold plugin at /plugins/hold (bark contrib/docker/cln.Dockerfile),
# plus openssl for the faucet repo's start script, which makes the gRPC certificates
FROM --platform=linux/amd64 docker.io/secondark/cln-hold:v26.06.10-efc7d5f

RUN apt-get update && apt-get install -y --no-install-recommends openssl ca-certificates && rm -rf /var/lib/apt/lists/*

ADD ./contrib/docker/cln_start.sh /root/cln/start.sh
RUN chmod a+x /root/cln/start.sh
