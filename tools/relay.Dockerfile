FROM python:3.12-alpine
WORKDIR /app
COPY stream_relay.py .
ENV OPENUI_RELAY_BIND=0.0.0.0
ENV OPENUI_RELAY_PORT=8788
EXPOSE 8788
USER 65534:65534
CMD ["python", "-u", "stream_relay.py"]
