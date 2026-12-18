# Etapa de compilación: construye el proyecto y junta las dependencias del runtime
FROM maven:3.9-eclipse-temurin-17 AS build
WORKDIR /app

# Primero copiamos solo el pom para aprovechar la caché de capas de Docker
COPY pom.xml ./
RUN mvn -B -q dependency:go-offline || true

COPY src ./src
# El empaquetado genera target/classes, src/main/resources/xava/dtds y el WAR
RUN mvn -B package -DskipTests
# Dependencias de runtime (OpenXava incluye Tomcat embebido, HSQLDB, etc.)
RUN mvn -B dependency:copy-dependencies -DoutputDirectory=/app/deps -DincludeScope=runtime
# Explode del WAR: el servidor embebido usa target/Saboreate como docBase
RUN cd /app/target && mkdir -p Saboreate && cd Saboreate && jar -xf ../Saboreate.war

# Etapa de ejecución: JRE ligero que arranca la clase run.Saboreate.
# El servidor embebido de OpenXava resuelve rutas relativas al directorio
# de trabajo, por lo que reproducimos la raíz del proyecto:
#   /app/target/Saboreate (docBase), /app/target/classes,
#   /app/src/main/webapp y /app/data
FROM eclipse-temurin:17-jre
WORKDIR /app

COPY --from=build /app/target/Saboreate /app/target/Saboreate
COPY --from=build /app/target/classes /app/target/classes
COPY --from=build /app/src/main/webapp /app/src/main/webapp
COPY --from=build /app/deps /app/deps

# Directorio de trabajo de la base de datos HSQLDB (debe ser escribible)
RUN mkdir -p /app/data

EXPOSE 8080 1666

ENTRYPOINT ["java", "-cp", "/app/target/classes:/app/deps/*", "com.altermann.Saboreate.run.Saboreate"]
