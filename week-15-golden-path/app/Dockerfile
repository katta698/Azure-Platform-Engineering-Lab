# The smallest thing that can prove a path end to end: a web server whose
# page names the commit it was built from.
#
# That marker is the week's evidence. "A container app is running" proves
# nothing about the pipeline -- the page has to carry the SHA of the commit
# that triggered the build, so the thing served can be tied to the thing
# pushed.
FROM nginx:alpine

ARG GIT_SHA=local
LABEL org.opencontainers.image.revision=$GIT_SHA

COPY nginx.conf /etc/nginx/conf.d/default.conf
RUN printf '<!doctype html><title>orders</title><h1>orders service</h1><p>build: %s</p><p>deployed by a push, no human in the loop</p>\n' \
      "$GIT_SHA" > /usr/share/nginx/html/index.html

EXPOSE 8080
