FROM alpine:3.20
RUN apk add --no-cache dovecot
COPY dovecot.conf /etc/dovecot/dovecot.conf
CMD ["dovecot", "-F"]
