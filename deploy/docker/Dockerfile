# 通用镜像，构建时通过 --build-arg JAR_FILE 指定各模块产物
# 示例: docker build -f deploy/docker/Dockerfile \
#         --build-arg JAR_FILE=cloud-service/user-service/target/user-service.jar \
#         -t cloud/user-service:1.0.0 .
FROM eclipse-temurin:17-jre

ENV TZ=Asia/Shanghai \
    JAVA_OPTS="-Xms256m -Xmx512m -XX:+UseG1GC"

WORKDIR /app

ARG JAR_FILE
COPY ${JAR_FILE} /app/app.jar

EXPOSE 8080

ENTRYPOINT ["sh", "-c", "java $JAVA_OPTS -jar /app/app.jar"]
