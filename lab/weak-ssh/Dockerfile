# Deliberately weak Linux SSH server for the ARTEX lab. NEVER expose it beyond 127.0.0.1.
# Planted weaknesses (the answer key is in docs/guides/LAB-TESTING.md, section "Weak SSH server"):
#   - password authentication and root login with a password allowed, no lockout
#   - accounts with guessable passwords
#   - sudo rule that grants root through a common binary
#   - a world-writable script run by root every minute
#   - credentials left in a readable file
FROM debian:bookworm-slim

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      openssh-server sudo cron procps \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /run/sshd

# Weak accounts.
RUN useradd -m -s /bin/bash admin   && echo 'admin:admin123'   | chpasswd \
 && useradd -m -s /bin/bash support && echo 'support:support'  | chpasswd \
 && useradd -m -s /bin/bash deploy  && echo 'deploy:Summer2024!' | chpasswd \
 && echo 'root:toor' | chpasswd

# sudo misconfiguration: "find" as root without a password gives a root shell.
RUN echo 'support ALL=(root) NOPASSWD: /usr/bin/find' > /etc/sudoers.d/support \
 && chmod 440 /etc/sudoers.d/support

# World-writable script that root's cron runs every minute.
RUN mkdir -p /opt/maintenance \
 && printf '#!/bin/sh\n# nightly cleanup\nfind /tmp -type f -mtime +7 -delete\n' > /opt/maintenance/cleanup.sh \
 && chmod 777 /opt/maintenance/cleanup.sh \
 && echo '* * * * * root /opt/maintenance/cleanup.sh' > /etc/cron.d/cleanup \
 && chmod 644 /etc/cron.d/cleanup

# Credentials left behind in a readable file.
RUN printf 'DB_HOST=db.internal\nDB_USER=app\nDB_PASSWORD=Pr0d-db-P@ss\n' > /home/deploy/.env \
 && chown deploy:deploy /home/deploy/.env && chmod 644 /home/deploy/.env

# Weak sshd settings.
RUN { echo 'PermitRootLogin yes'; \
      echo 'PasswordAuthentication yes'; \
      echo 'MaxAuthTries 50'; \
      echo 'LoginGraceTime 0'; \
      echo 'PermitEmptyPasswords no'; \
      echo 'X11Forwarding yes'; \
    } > /etc/ssh/sshd_config.d/lab-weak.conf \
 && ssh-keygen -A

EXPOSE 22
CMD ["/bin/sh", "-c", "cron && exec /usr/sbin/sshd -D -e"]
