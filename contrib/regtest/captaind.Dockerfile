# Second's own captaind and watchmand image (bark tag server-0.9.0), the one bark's
# contrib/docker/docker-compose.yml uses, with the faucet repo's start script. Matches ark.second.tech
FROM --platform=linux/amd64 docker.io/secondark/captaind:0.9.0

ADD ./contrib/docker/captaind_start.sh /entrypoint.sh
RUN chmod a+x /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]
CMD []
