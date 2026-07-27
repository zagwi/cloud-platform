#!/usr/bin/env bash
# Build tool: full package + build all business images
# Can be run directly (package + build 5 business images), or sourced by start-services.sh etc. to reuse
# MODE / VERSION variables and build_images function (when sourced, no auto-build; caller invokes build_images on demand)
# Note: do NOT use set -e, to avoid leaking errexit into the calling script when sourced (start-services.sh intentionally disables it)

# Project root (single path anchor, overridable via env var)
ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"

# Business service run mode (edit here to switch in start-services.sh / start-docker.sh, no env var needed):
#   process -> host java -jar
#   image   -> build images first, then start containers via docker compose
MODE=image
VERSION=${VERSION:-1.0.0}

# Pin JDK 17 for the build (project targets Java 17; Lombok 1.18.34 does not support newer JDKs,
# a higher default JDK (e.g. mise-managed 26) crashes javac with "TypeTag :: UNKNOWN").
# Overridable via env var; must point to a JDK 17 home.
JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-17-openjdk}"

declare -A MODULES=(
  [cloud-gateway]="cloud-gateway/target/cloud-gateway.jar"
  [user-service]="cloud-service/user-service/target/user-service.jar"
  [order-service]="cloud-service/order-service/target/order-service.jar"
  [consumer-service]="cloud-service/consumer-service/target/consumer-service.jar"
  [cloud-job]="cloud-job/target/cloud-job.jar"
)

build_images() {
  # Enforce JDK 17 (see JAVA_HOME note above); fail fast if it is missing instead of silently using a wrong JDK
  if [ ! -x "$JAVA_HOME/bin/javac" ]; then
    echo "build failed: JDK 17 not found at JAVA_HOME=$JAVA_HOME (install it or set JAVA_HOME to a JDK 17 home)"; return 1
  fi
  export JAVA_HOME
  export PATH="$JAVA_HOME/bin:$PATH"
  echo "==> 0. Using JDK: $("$JAVA_HOME/bin/java" -version 2>&1 | head -1)"

  echo "==> 1. Maven full package"
  mvn -f "$ROOT/pom.xml" clean package -DskipTests || { echo "build failed"; return 1; }

  echo "==> 2. Build Docker images"
  for name in "${!MODULES[@]}"; do
    echo "  -> cloud/${name}:${VERSION}"
    docker build -f "$ROOT/deploy/docker/Dockerfile" \
      --build-arg JAR_FILE="${MODULES[$name]}" \
      -t "cloud/${name}:${VERSION}" "$ROOT" || { echo "image build failed: $name"; return 1; }
  done
  echo "==> Done. Deploy: kubectl apply -f deploy/kubernetes/"
}

# All business image tags (derived from MODULES), used by ensure_images for existence checks
ALL_IMAGES=()
for _n in "${!MODULES[@]}"; do ALL_IMAGES+=("cloud/${_n}:${VERSION}"); done
unset _n

# Unified build decision shared by start-docker.sh / start-k3d.sh / start-services.sh, so the
# "rebuild vs reuse" behavior never drifts between stacks. A single tri-state var BUILD_MODE:
#   BUILD_MODE=rebuild     -> full rebuild: always run mvn clean package + docker build, then start
#   BUILD_MODE=skip        -> reuse only: never build; just verify required images exist (fail loudly if not)
#   BUILD_MODE=incremental -> default: build only if a required image is MISSING, or any repo source
#                             file is NEWER than the oldest required image; otherwise reuse directly
# Legacy REBUILD=1 / SKIP_BUILD=1 are still accepted and mapped onto BUILD_MODE for backward compat.
# Args: image tags to require/verify (defaults to ALL_IMAGES; k3d passes only its 4).
# Returns non-zero on build failure, or on skip with a missing image.
ensure_images() {
  local imgs=("$@")
  [ ${#imgs[@]} -gt 0 ] || imgs=("${ALL_IMAGES[@]}")

  # Normalize legacy booleans into the single tri-state BUILD_MODE (kept for backward compat)
  case "${BUILD_MODE:-}" in
    rebuild|skip|incremental) ;;
    *)
      if [ "${REBUILD:-0}" = "1" ]; then BUILD_MODE=rebuild
      elif [ "${SKIP_BUILD:-0}" = "1" ]; then BUILD_MODE=skip
      else BUILD_MODE=incremental; fi
      ;;
  esac

  if [ "$BUILD_MODE" = "rebuild" ]; then
    echo "==> ensure_images: BUILD_MODE=rebuild -> full rebuild"
    build_images; return $?
  fi

  if [ "$BUILD_MODE" = "skip" ]; then
    local missing=0 img
    for img in "${imgs[@]}"; do
      docker image inspect "$img" >/dev/null 2>&1 || { echo "  missing image: $img"; missing=1; }
    done
    if [ "$missing" = "1" ]; then
      echo "==> ensure_images: BUILD_MODE=skip but some images are missing; run with BUILD_MODE=incremental (or rebuild) to build them first."
      return 1
    fi
    echo "==> ensure_images: BUILD_MODE=skip -> reuse existing images, skip build"
    return 0
  fi

  # default: incremental decision (rebuild if any image missing OR sources newer than oldest image)
  local need="" img
  for img in "${imgs[@]}"; do
    docker image inspect "$img" >/dev/null 2>&1 || need="image missing: $img"
  done
  if [ -z "$need" ]; then
    local oldest="" t
    for img in "${imgs[@]}"; do
      t=$(date -d "$(docker image inspect -f '{{.Created}}' "$img")" +%s)
      if [ -z "$oldest" ] || [ "$t" -lt "$oldest" ]; then oldest=$t; fi
    done
    local newest
    newest=$(find "$ROOT" -path '*/target' -prune -o -type f \( -name '*.java' -o -name '*.yml' -o -name '*.yaml' -o -name '*.xml' -o -name '*.sql' -o -name '*.properties' -o -name 'Dockerfile' \) -printf '%T@\n' 2>/dev/null | sort -rn | head -1 | cut -d. -f1)
    if [ -n "$newest" ] && [ "$newest" -gt "$oldest" ]; then
      need="source updated (source $(date -d @"$newest" '+%F %T') > image $(date -d @"$oldest" '+%F %T'))"
    fi
  fi

  if [ -n "$need" ]; then
    echo "==> ensure_images: build needed ($need)"
    build_images; return $?
  fi
  echo "==> ensure_images: images up to date, skip build (reuse and start directly)"
  return 0
}

# Build only when run directly; when sourced, only provide variables/functions
if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  build_images
fi
