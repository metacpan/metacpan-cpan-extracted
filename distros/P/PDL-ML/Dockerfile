FROM perl:5.40-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential cpanminus && \
    rm -rf /var/lib/apt/lists/* && \
    cpanm PDL

WORKDIR /src/PDL-ML
COPY . .
RUN perl Makefile.PL && make && prove -bv t/
