# Second's own bark CLI image (bark tag bark-0.9.0) with the faucet repo's start script
FROM docker.io/secondark/bark:0.9.0

ADD ./contrib/docker/bark_start.sh /entrypoint.sh
RUN chmod a+x /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]
CMD []
