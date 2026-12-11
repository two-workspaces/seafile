# Seafile Community Edition from Seafile Ltd's own image (nginx, seaf-server, the Go
# file server, seafevents and Seahub under phusion's my_init). Bump the tag to
# upgrade: the image runs its own upgrade scripts on boot.
FROM seafileltd/seafile-mc:14.0.12

COPY railway-entrypoint.sh railway-check.py railway-notice.py /usr/local/share/railway/

RUN set -eux; \
  chmod 755 /usr/local/share/railway/railway-entrypoint.sh; \
  # nginx "auto" starts one worker per host CPU (dozens on Railway): wasted memory and
  # fork failures. Two are plenty behind Railway's edge.
  sed -i 's/^worker_processes auto;/worker_processes 2;/' /etc/nginx/nginx.conf; \
  grep -q '^worker_processes 2;' /etc/nginx/nginx.conf; \
  # Seahub's gunicorn is written with 5 workers x 4 threads (~0.5 GB on its own). Read the
  # count from SEAHUB_WORKERS instead; the wrapper also rewrites existing configs.
  f=/opt/seafile/seafile-server-14.0.12/setup-seafile-mysql.py; \
  sed -i "s/^workers = 5$/workers = int(os.environ.get('SEAHUB_WORKERS', '2'))/" "$f"; \
  grep -q "SEAHUB_WORKERS" "$f"

ENV PORT=80
EXPOSE 80
ENTRYPOINT ["/usr/local/share/railway/railway-entrypoint.sh"]
CMD ["/sbin/my_init", "--", "/scripts/enterpoint.sh"]
