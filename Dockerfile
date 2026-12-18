FROM python:3.12-slim
RUN apt-get update && apt-get install -y --no-install-recommends openjdk-21-jdk-headless curl unzip && rm -rf /var/lib/apt/lists/*
RUN pip install --no-cache-dir orekit_jpype numpy scipy
RUN curl -sfL -o /tmp/od.zip https://gitlab.orekit.org/orekit/orekit-data/-/archive/main/orekit-data-main.zip \
 && unzip -q /tmp/od.zip -d /opt && mv /opt/orekit-data-main /opt/orekit-data && rm /tmp/od.zip
ENV OREKIT_DATA=/opt/orekit-data
WORKDIR /work
