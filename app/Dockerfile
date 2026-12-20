# Build the static executable and verify the data with make image.
ARG RUNTIME=gcr.io/distroless/static-debian13:nonroot@sha256:8ce6dd87e9823c5b48dcfb2c8604714ccb351ce59607327bcc4957448da279b5
FROM ${RUNTIME}
LABEL org.opencontainers.image.source="https://github.com/alirezanikooei/geoip-on-kubernetes"
LABEL org.opencontainers.image.description="IP Geolocation by DB-IP https://db-ip.com/ (CC BY 4.0)"
WORKDIR /app
COPY --chmod=0444 country.mmdb .
COPY --chmod=0555 geoip .
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/app/geoip"]
