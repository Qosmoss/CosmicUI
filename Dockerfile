# every build dependency lives here
FROM docker.io/library/alpine:edge

# deps
RUN apk add --no-cache android-tools attr bash ca-certificates coreutils curl \
    erofs-utils file findutils gawk git grep lz4 openjdk21-jre-headless sed \
    tar unzip xxd
# a musl zipalign; the one bundled with uber-apk-signer needs glibc
RUN apk add --no-cache \
    --repository=https://dl-cdn.alpinelinux.org/alpine/edge/testing android-build-tools

ENV APKTOOL_JAR=/opt/apktool.jar \
    APK_SIGNER_JAR=/opt/uber-apk-signer.jar

RUN curl -fLsS --retry 4 -o /tmp/samloader.zip \
        https://github.com/topjohnwu/samloader-rs/releases/download/2.2.0/samloader-v2.2.0-linux-x86_64.zip \
    && unzip -ojq /tmp/samloader.zip '*samloader' -d /usr/local/bin \
    && chmod +x /usr/local/bin/samloader \
    && rm /tmp/samloader.zip \
    && curl -fLsS --retry 4 -o "$APKTOOL_JAR" \
        https://github.com/iBotPeaches/Apktool/releases/download/v2.11.1/apktool_2.11.1.jar \
    && curl -fLsS --retry 4 -o "$APK_SIGNER_JAR" \
        https://github.com/patrickfav/uber-apk-signer/releases/download/v1.3.0/uber-apk-signer-1.3.0.jar \
    && git config --system --add safe.directory /work

ENV IN_CONTAINER=1
WORKDIR /work
