FROM nginx:1.27-alpine
ENV BACKEND_URL=http://backend:8000 BACKEND_HOST=backend
COPY templates /etc/nginx/templates
COPY index.html /usr/share/nginx/html/
COPY app /usr/share/nginx/html/app
