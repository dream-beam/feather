#!/usr/bin/env bash
# ==============================================================================
# install_services_ubuntu2604.sh
#
# Self-contained user-space installer (no root/sudo or Docker required) for:
#   1. EPICS Archiver Appliance 2.5.0  (http://localhost:17665/mgmt/ui/index.html)
#      - GitHub: https://github.com/archiver-appliance/epicsarchiverap (tag 2.5.0)
#      - Runs all 4 apps (mgmt, engine, etl, retrieval) in a single Tomcat 11 JVM
#      - Persistent SQLite WAL config DB + STS (/dev/shm) / MTS / LTS PB storage
#   2. ChannelFinder Service 5.2.1     (http://localhost:8080/ChannelFinder)
#      - GitHub: https://github.com/ChannelFinder/ChannelFinderService (tag v5.2.1)
#      - Backed by single-node Elasticsearch 8.18.0 (http://127.0.0.1:9200)
#      - Wired to Archiver Appliance (aa.enabled=true -> http://localhost:17665)
#   3. pyCFClient (Python ChannelFinder client)
#      - GitHub: https://github.com/ChannelFinder/pyCFClient
#
# Usage:
#   ./install_services_ubuntu2604.sh [options]
#
# Options:
#   --services-dir DIR   Target directory (default: $HOME/epics/services)
#   --ca-addr-list IP    EPICS_CA_ADDR_LIST for Archiver Engine (default: 192.168.10.255)
#   -h, --help           Show this help message
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICES_DIR="${SERVICES_DIR:-$HOME/epics/services}"
CA_ADDR_LIST="${CA_ADDR_LIST:-192.168.10.255}"

# Official upstream download URLs
JDK25_URL="https://api.adoptium.net/v3/binary/latest/25/ga/linux/x64/jdk/hotspot/normal/eclipse"
TOMCAT_VER="11.0.30"
TOMCAT_URL="https://dlcdn.apache.org/tomcat/tomcat-11/v${TOMCAT_VER}/bin/apache-tomcat-${TOMCAT_VER}.tar.gz"
ARCHAPPL_VER="2.5.0"
ARCHAPPL_URL="https://github.com/archiver-appliance/epicsarchiverap/releases/download/${ARCHAPPL_VER}/archappl_v${ARCHAPPL_VER}.tar.gz"
SQLITE_JDBC_VER="3.49.1.0"
SQLITE_JDBC_URL="https://repo1.maven.org/maven2/org/xerial/sqlite-jdbc/${SQLITE_JDBC_VER}/sqlite-jdbc-${SQLITE_JDBC_VER}.jar"
ES_VER="8.18.0"
ES_URL="https://artifacts.elastic.co/downloads/elasticsearch/elasticsearch-${ES_VER}-linux-x86_64.tar.gz"
CF_VER="5.2.1"
CF_URL="https://github.com/ChannelFinder/ChannelFinderService/releases/download/v${CF_VER}/ChannelFinder-${CF_VER}.jar"
PYCF_REPO="https://github.com/ChannelFinder/pyCFClient.git"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --services-dir)
            SERVICES_DIR="$2"; shift 2 ;;
        --ca-addr-list)
            CA_ADDR_LIST="$2"; shift 2 ;;
        -h|--help)
            sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *)
            echo "ERROR: Unknown argument: $1" >&2
            exit 1 ;;
    esac
done

SERVICES_DIR="$(realpath -m "$SERVICES_DIR")"
DL_DIR="$SERVICES_DIR/downloads"
DATA_DIR="$SERVICES_DIR/data"
LOG_DIR="$HOME/epics/logs"

mkdir -p "$DL_DIR" "$DATA_DIR" "$LOG_DIR"

download_if_missing() {
    local file="$1"
    local url="$2"
    if [[ ! -s "$DL_DIR/$file" ]]; then
        echo "==> Downloading $file from $url"
        curl -fsSL -o "$DL_DIR/$file" "$url"
    else
        echo "==> Using cached $DL_DIR/$file"
    fi
}

# ------------------------------------------------------------------------------
# 1. Download Upstream Releases
# ------------------------------------------------------------------------------
download_if_missing "jdk25.tar.gz"                                 "$JDK25_URL"
download_if_missing "apache-tomcat-${TOMCAT_VER}.tar.gz"           "$TOMCAT_URL"
download_if_missing "archappl_v${ARCHAPPL_VER}.tar.gz"             "$ARCHAPPL_URL"
download_if_missing "sqlite-jdbc-${SQLITE_JDBC_VER}.jar"           "$SQLITE_JDBC_URL"
download_if_missing "elasticsearch-${ES_VER}-linux-x86_64.tar.gz"  "$ES_URL"
download_if_missing "ChannelFinder-${CF_VER}.jar"                  "$CF_URL"

# ------------------------------------------------------------------------------
# 2. Unpack Adoptium Temurin JDK 25
# ------------------------------------------------------------------------------
if [[ ! -x "$SERVICES_DIR/jdk25/bin/java" ]]; then
    echo "==> Extracting Adoptium Temurin JDK 25 into $SERVICES_DIR/jdk25..."
    rm -rf "$SERVICES_DIR/jdk25" "$SERVICES_DIR/jdk25_tmp"
    mkdir -p "$SERVICES_DIR/jdk25_tmp"
    tar -zxf "$DL_DIR/jdk25.tar.gz" -C "$SERVICES_DIR/jdk25_tmp"
    mv "$SERVICES_DIR/jdk25_tmp"/jdk-* "$SERVICES_DIR/jdk25"
    rmdir "$SERVICES_DIR/jdk25_tmp"
fi

export JAVA_HOME="$SERVICES_DIR/jdk25"
export PATH="$JAVA_HOME/bin:$PATH"
echo "==> JAVA_HOME = $JAVA_HOME ($("$JAVA_HOME/bin/java" -version 2>&1 | head -n 1))"

# ------------------------------------------------------------------------------
# 3. Install & Configure EPICS Archiver Appliance 2.5.0 (Single-Tomcat 11 + SQLite WAL)
# ------------------------------------------------------------------------------
AA_DIR="$SERVICES_DIR/archiver"
AA_CONF="$AA_DIR/conf"
AA_TOMCAT="$AA_DIR/tomcat"
AA_DB_DIR="$DATA_DIR/archiver/db"
AA_MTS_DIR="$DATA_DIR/archiver/mts"
AA_LTS_DIR="$DATA_DIR/archiver/lts"

mkdir -p "$AA_CONF" "$AA_DB_DIR" "$AA_MTS_DIR" "$AA_LTS_DIR"

echo "==> Setting up EPICS Archiver Appliance ${ARCHAPPL_VER} in $AA_DIR..."
rm -rf "$AA_TOMCAT" "$AA_DIR/wars_tmp"
mkdir -p "$AA_TOMCAT" "$AA_DIR/wars_tmp"
tar -zxf "$DL_DIR/apache-tomcat-${TOMCAT_VER}.tar.gz" --strip-components=1 -C "$AA_TOMCAT"
rm -rf "$AA_TOMCAT/webapps"/*

# Extract the 4 WARs using singletomcat shared-jar layout (matches official Dockerfile)
tar -zxf "$DL_DIR/archappl_v${ARCHAPPL_VER}.tar.gz" -C "$AA_DIR/wars_tmp" mgmt.war engine.war etl.war retrieval.war
for app in mgmt engine etl retrieval; do
    mkdir -p "$AA_TOMCAT/webapps/$app"
    (cd "$AA_TOMCAT/webapps/$app" && "$JAVA_HOME/bin/jar" xf "$AA_DIR/wars_tmp/${app}.war")
done

# Copy default policies.py & SQL schema before moving shared jars
if [[ ! -f "$AA_CONF/policies.py" ]]; then
    cp -f "$AA_TOMCAT/webapps/mgmt/WEB-INF/classes/policies.py" "$AA_CONF/policies.py"
fi
cp -f "$AA_TOMCAT/webapps/mgmt/install/archappl_sqlite.sql" "$AA_CONF/archappl_sqlite.sql"

# Move shared jars into Tomcat common lib/ so Hazelcast & JDBC share classloaders cleanly
cp -f "$AA_TOMCAT/webapps/mgmt/WEB-INF/lib"/*.jar "$AA_TOMCAT/lib/"
cp -f "$DL_DIR/sqlite-jdbc-${SQLITE_JDBC_VER}.jar" "$AA_TOMCAT/lib/"
rm -rf "$AA_TOMCAT/webapps/mgmt/WEB-INF/lib" \
       "$AA_TOMCAT/webapps/engine/WEB-INF/lib"/* \
       "$AA_TOMCAT/webapps/etl/WEB-INF/lib"/* \
       "$AA_TOMCAT/webapps/retrieval/WEB-INF/lib"/* \
       "$AA_DIR/wars_tmp"

# Initialize persistent SQLite configuration DB if not yet created
if [[ ! -s "$AA_DB_DIR/archappl.sqlite" ]]; then
    echo "    Initializing persistent SQLite database at $AA_DB_DIR/archappl.sqlite..."
    python3 - "$AA_DB_DIR/archappl.sqlite" "$AA_CONF/archappl_sqlite.sql" <<'PYEOF'
import sqlite3, sys, pathlib
db_path, sql_path = sys.argv[1], sys.argv[2]
conn = sqlite3.connect(db_path)
conn.execute("PRAGMA journal_mode=WAL;")
conn.executescript(pathlib.Path(sql_path).read_text())
conn.commit()
conn.close()
PYEOF
fi

# Configure Tomcat 11 server.xml (HTTP 17665, shutdown 18005)
cat > "$AA_TOMCAT/conf/server.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<Server port="18005" shutdown="SHUTDOWN">
  <Listener className="org.apache.catalina.startup.VersionLoggerListener" />
  <Listener className="org.apache.catalina.core.JreMemoryLeakPreventionListener" />
  <Listener className="org.apache.catalina.mbeans.GlobalResourcesLifecycleListener" />
  <Listener className="org.apache.catalina.core.ThreadLocalLeakPreventionListener" />

  <Service name="Catalina">
    <Connector port="17665" protocol="HTTP/1.1" connectionTimeout="20000" maxParameterCount="10000" />
    <Engine name="Catalina" defaultHost="localhost">
      <Host name="localhost" appBase="webapps" unpackWARs="true" autoDeploy="false">
        <Valve className="org.apache.catalina.valves.AccessLogValve" directory="logs"
               prefix="archappl_access_log" suffix=".txt"
               pattern="%h %l %u %t &quot;%r&quot; %s %b" />
      </Host>
    </Engine>
  </Service>
</Server>
EOF

# Configure Tomcat 11 context.xml with delegating classloader & SQLite WAL DataSource
cat > "$AA_TOMCAT/conf/context.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<Context>
    <WatchedResource>WEB-INF/web.xml</WatchedResource>
    <Loader delegate="true"/>
    <Resource name="jdbc/archappl"
              auth="Container"
              type="javax.sql.DataSource"
              factory="org.apache.tomcat.jdbc.pool.DataSourceFactory"
              maxActive="1"
              maxIdle="1"
              minIdle="1"
              initialSize="1"
              maxWait="30000"
              validationQuery="SELECT 1"
              driverClassName="org.sqlite.JDBC"
              url="jdbc:sqlite:${AA_DB_DIR}/archappl.sqlite?journal_mode=WAL&amp;busy_timeout=15000"
              username=""
              password="" />
</Context>
EOF

cat > "$AA_TOMCAT/lib/log4j2.xml" <<'EOF'
<Configuration>
   <Appenders>
       <Console name="STDOUT" target="SYSTEM_OUT">
           <PatternLayout pattern="%d %-5p [%t] %C{2} (%F:%L) - %m%n"/>
       </Console>
   </Appenders>
   <Loggers>
       <Root level="INFO">
           <AppenderRef ref="STDOUT"/>
       </Root>
   </Loggers>
</Configuration>
EOF

cat > "$AA_CONF/appliances.xml" <<'EOF'
<appliances>
  <appliance>
    <identity>appliance0</identity>
    <cluster_inetport>localhost:16670</cluster_inetport>
    <mgmt_url>http://localhost:17665/mgmt/bpl</mgmt_url>
    <engine_url>http://localhost:17665/engine/bpl</engine_url>
    <etl_url>http://localhost:17665/etl/bpl</etl_url>
    <retrieval_url>http://localhost:17665/retrieval/bpl</retrieval_url>
    <data_retrieval_url>http://localhost:17665/retrieval</data_retrieval_url>
  </appliance>
</appliances>
EOF

cat > "$AA_CONF/archappl.properties" <<'EOF'
org.epics.archiverappliance.config.ConvertPVNameToKey.siteNameSpaceSeparators=[\\:\\-]
org.epics.archiverappliance.config.ConvertPVNameToKey.siteNameSpaceTerminator=:
org.epics.archiverappliance.mgmt.bpl.ArchivePVAction.minimumSamplingPeriod=0.05
org.epics.archiverappliance.config.PVTypeInfo.secondsToBuffer=5
org.epics.archiverappliance.config.PVTypeInfo.sampleBufferCapacityAdjustment=1.0
org.epics.archiverappliance.retrieval.DefaultUseReducedPostProcessor=org.epics.archiverappliance.retrieval.postprocessors.TwoWeekRaw
org.epics.archiverappliance.engine.epics.JCAConfigGen.useCAJ=true
org.epics.archiverappliance.engine.epics.JCAConfigGen.dispatcher=org.epics.archiverappliance.engine.epics.JCAEventDispatcherBasedOnPVName
org.epics.archiverappliance.engine.epics.commandThreadCount=4
org.epics.archiverappliance.engine.epics.scanJitterFactor=0.95
org.epics.archiverappliance.engine.epics.scanThreadCount=1
org.epics.archiverappliance.engine.epics.writeThreadCount=0
org.epics.archiverappliance.etl.common.OutOfSpaceHandling=DELETE_SRC_STREAMS_IF_FIRST_DEST_WHEN_OUT_OF_SPACE
org.epics.archiverappliance.config.RuntimeKeys=DESC
org.epics.archiverappliance.engine.util.EngineContext.disconnectCheckTimeoutInMinutes=0
org.epics.archiverappliance.engine.archivePVSonStartup.determineLastKnownEventFromStores=false
org.epics.archiverappliance.mgmt.MgmtRuntimeState.initialDelayBeforeStartingArchiveRequests=2
org.epics.archiverappliance.mgmt.MgmtRuntimeState.archivePVWorkflowTickSeconds=3
org.epics.archiverappliance.retrieval.DataRetrievalServlet.proxyRetrievalRequest=false
org.epics.archiverappliance.mgmt.bpl.ReassignAppliance=false
EOF

cat > "$AA_TOMCAT/bin/setenv.sh" <<EOF
#!/usr/bin/env bash
export JAVA_HOME="$JAVA_HOME"
export ARCHAPPL_MYIDENTITY="appliance0"
export ARCHAPPL_APPLIANCES="$AA_CONF/appliances.xml"
export ARCHAPPL_PROPERTIES_FILENAME="$AA_CONF/archappl.properties"
export ARCHAPPL_POLICIES="$AA_CONF/policies.py"
export ARCHAPPL_PERSISTENCE_LAYER="org.epics.archiverappliance.config.persistence.MySQLPersistence"
export ARCHAPPL_ALL_APPS_ON_ONE_JVM="true"
export ARCHAPPL_SHORT_TERM_FOLDER="/dev/shm/archappl_sts"
export ARCHAPPL_MEDIUM_TERM_FOLDER="$AA_MTS_DIR"
export ARCHAPPL_LONG_TERM_FOLDER="$AA_LTS_DIR"
mkdir -p "\$ARCHAPPL_SHORT_TERM_FOLDER" "\$ARCHAPPL_MEDIUM_TERM_FOLDER" "\$ARCHAPPL_LONG_TERM_FOLDER"

export EPICS_CA_AUTO_ADDR_LIST="NO"
export EPICS_CA_ADDR_LIST="${CA_ADDR_LIST}"
export EPICS_CA_MAX_ARRAY_BYTES="33554432"

export CATALINA_PID="$AA_DIR/archiver.pid"
export CATALINA_OUT="$LOG_DIR/archiver.log"
export JAVA_OPTS="-Xms512m -Xmx1536m -Djava.awt.headless=true"
EOF
chmod +x "$AA_TOMCAT/bin/setenv.sh"

# ------------------------------------------------------------------------------
# 4. Install & Configure Elasticsearch 8.18.0 (Single-Node Backend for ChannelFinder)
# ------------------------------------------------------------------------------
ES_DIR="$SERVICES_DIR/elasticsearch"
ES_DATA_DIR="$DATA_DIR/elasticsearch"
ES_LOG_DIR="$LOG_DIR/elasticsearch"
mkdir -p "$ES_DATA_DIR" "$ES_LOG_DIR"

if [[ ! -x "$ES_DIR/bin/elasticsearch" ]]; then
    echo "==> Extracting Elasticsearch ${ES_VER} into $ES_DIR..."
    rm -rf "$ES_DIR"
    mkdir -p "$ES_DIR"
    tar -zxf "$DL_DIR/elasticsearch-${ES_VER}-linux-x86_64.tar.gz" --strip-components=1 -C "$ES_DIR"
fi

cat > "$ES_DIR/config/elasticsearch.yml" <<EOF
cluster.name: channelfinder
node.name: cf-node-1
path.data: ${ES_DATA_DIR}
path.logs: ${ES_LOG_DIR}
network.host: 127.0.0.1
http.port: 9200
discovery.type: single-node
xpack.security.enabled: false
xpack.ml.enabled: false
EOF

cat > "$ES_DIR/config/jvm.options.d/heap.options" <<'EOF'
-Xms512m
-Xmx512m
EOF

# ------------------------------------------------------------------------------
# 5. Install & Configure ChannelFinder Service 5.2.1
# ------------------------------------------------------------------------------
CF_DIR="$SERVICES_DIR/channelfinder"
mkdir -p "$CF_DIR"
cp -f "$DL_DIR/ChannelFinder-${CF_VER}.jar" "$CF_DIR/ChannelFinder.jar"

cat > "$CF_DIR/application.properties" <<'EOF'
# ChannelFinder HTTP (8080) & HTTPS (8443)
server.port=8443
server.http.enable=true
server.http.port=8080

# Elasticsearch 8 single-node backend
elasticsearch.host_urls=http://127.0.0.1:9200
elasticsearch.network.host=127.0.0.1
elasticsearch.http.port=9200
elasticsearch.create.indices=true

# Demo authentication (GET queries are open; PUT/POST/DELETE use Basic Auth)
ldap.enabled=false
embedded_ldap.enabled=false
demo_auth.enabled=true
demo_auth.delimiter.roles=:
demo_auth.users=admin,user
demo_auth.pwds=adminPass,userPass
demo_auth.roles=ADMIN:USER,USER

admin-groups=cf-admins,sys-admins,ADMIN
channel-groups=cf-channels,USER,ADMIN
property-groups=cf-properties,USER,ADMIN
tag-groups=cf-tags,USER,ADMIN

# Automatic EPICS Archiver Appliance integration
aa.enabled=true
aa.urls={'default': 'http://localhost:17665'}
aa.default_alias=default
aa.pva=false
aa.archive_property_name=archive
aa.archiver_property_name=archiver
aa.timeout_seconds=15
aa.connect_timeout_seconds=5
EOF

# ------------------------------------------------------------------------------
# 6. Install pyCFClient (Python client for ChannelFinder) if Python pip is available
# ------------------------------------------------------------------------------
if command -v pip >/dev/null 2>&1; then
    if ! python3 -c "import channelfinder" >/dev/null 2>&1; then
        echo "==> Installing pyCFClient into current Python environment from $PYCF_REPO..."
        pip install -q "git+${PYCF_REPO}" || echo "    [Note] Optional pyCFClient pip install skipped"
    fi
fi

# ------------------------------------------------------------------------------
# 7. Create Desktop Icon & Launcher Wrapper (if ~/Desktop exists)
# ------------------------------------------------------------------------------
cat > "$SERVICES_DIR/epics_services.svg" <<'SVGEOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0%" stop-color="#0f172a"/>
      <stop offset="100%" stop-color="#1e3a8a"/>
    </linearGradient>
    <linearGradient id="accent" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0%" stop-color="#38bdf8"/>
      <stop offset="100%" stop-color="#34d399"/>
    </linearGradient>
  </defs>
  <rect x="6" y="6" width="116" height="116" rx="26" fill="url(#bg)" stroke="#38bdf8" stroke-width="3"/>
  <ellipse cx="44" cy="40" rx="20" ry="7" fill="none" stroke="#38bdf8" stroke-width="4"/>
  <path d="M24 40 v34 c0 4 9 7 20 7 s20-3 20-7 V40" fill="none" stroke="#38bdf8" stroke-width="4"/>
  <path d="M24 57 c0 4 9 7 20 7 s20-3 20-7" fill="none" stroke="#38bdf8" stroke-width="3.5"/>
  <polyline points="20,98 42,98 52,82 64,108 76,72 86,94 108,94" fill="none" stroke="url(#accent)" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/>
  <circle cx="90" cy="44" r="18" fill="#10b981"/>
  <polygon points="85,35 85,53 100,44" fill="#ffffff"/>
</svg>
SVGEOF

if [[ ! -f "${SCRIPT_DIR}/launch_services_desktop.sh" ]]; then
    cat > "${SCRIPT_DIR}/launch_services_desktop.sh" <<'WRAPEOF'
#!/usr/bin/env bash
# Wrapper invoked by the Desktop launcher for EPICS Archiver & ChannelFinder
set -uo pipefail

ACTION="${1:-start}"
EPICS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ICON_PATH="${EPICS_DIR}/services/epics_services.svg"

echo "=================================================================="
echo "  ALS-PSD EPICS Services (${ACTION})"
echo "=================================================================="

case "$ACTION" in
    start)
        "${EPICS_DIR}/start_all_services.sh" start
        echo ""
        "${EPICS_DIR}/start_all_services.sh" status
        command -v notify-send >/dev/null 2>&1 && \
            notify-send -i "$ICON_PATH" "EPICS Services Ready" \
                "Archiver (localhost:17665) & ChannelFinder (localhost:8080) are running." || true
        ;;
    start-all)
        [[ -x "${EPICS_DIR}/start_all_iocs.sh" ]] && "${EPICS_DIR}/start_all_iocs.sh" start && echo ""
        "${EPICS_DIR}/start_all_services.sh" start
        echo ""
        [[ -x "${EPICS_DIR}/start_all_iocs.sh" ]] && "${EPICS_DIR}/start_all_iocs.sh" status && echo ""
        "${EPICS_DIR}/start_all_services.sh" status
        command -v notify-send >/dev/null 2>&1 && \
            notify-send -i "$ICON_PATH" "EPICS IOCs & Services Ready" \
                "All IOCs, Archiver (17665), and ChannelFinder (8080) are running." || true
        ;;
    status)
        "${EPICS_DIR}/start_all_services.sh" status
        [[ -x "${EPICS_DIR}/start_all_iocs.sh" ]] && echo "" && "${EPICS_DIR}/start_all_iocs.sh" status
        ;;
    stop)
        "${EPICS_DIR}/start_all_services.sh" stop
        command -v notify-send >/dev/null 2>&1 && \
            notify-send -i "$ICON_PATH" "EPICS Services Stopped" \
                "EPICS Archiver Appliance & ChannelFinder stopped." || true
        ;;
esac

echo ""
echo "Archiver Web UI : http://localhost:17665/mgmt/ui/index.html"
echo "ChannelFinder   : http://localhost:8080/ChannelFinder/resources/channels"
echo ""
read -r -t 15 -p "Press Enter to close (auto-closes in 15s)..." || true
WRAPEOF
    chmod +x "${SCRIPT_DIR}/launch_services_desktop.sh"
fi

if [[ -d "$HOME/Desktop" ]]; then
    DESKTOP_FILE="$HOME/Desktop/epics-services.desktop"
    cat > "$DESKTOP_FILE" <<DESKEOF
[Desktop Entry]
Version=1.0
Type=Application
Name=EPICS Archiver & ChannelFinder
Comment=Start EPICS Archiver Appliance (17665) and ChannelFinder (8080)
Exec=/usr/bin/gnome-terminal --title="EPICS Archiver & ChannelFinder" -- ${SCRIPT_DIR}/launch_services_desktop.sh start
Icon=${SERVICES_DIR}/epics_services.svg
Terminal=false
Categories=Science;Utility;
StartupNotify=true
Actions=Status;StartIOCsAndServices;OpenArchiverUI;StopServices;

[Desktop Action Status]
Name=Check Services & IOCs Status
Exec=/usr/bin/gnome-terminal --title="EPICS Status" -- ${SCRIPT_DIR}/launch_services_desktop.sh status

[Desktop Action StartIOCsAndServices]
Name=Start All IOCs + Archiver + ChannelFinder
Exec=/usr/bin/gnome-terminal --title="Start All EPICS IOCs & Services" -- ${SCRIPT_DIR}/launch_services_desktop.sh start-all

[Desktop Action OpenArchiverUI]
Name=Open Archiver Web UI (localhost:17665)
Exec=/usr/bin/xdg-open http://localhost:17665/mgmt/ui/index.html

[Desktop Action StopServices]
Name=Stop Archiver & ChannelFinder
Exec=/usr/bin/gnome-terminal --title="Stop EPICS Services" -- ${SCRIPT_DIR}/launch_services_desktop.sh stop
DESKEOF
    chmod +x "$DESKTOP_FILE"
    command -v gio >/dev/null 2>&1 && gio set "$DESKTOP_FILE" metadata::trusted true 2>/dev/null || true
    echo "==> Created Desktop launcher at $DESKTOP_FILE"
fi

echo ""
echo "==> EPICS Archiver Appliance ${ARCHAPPL_VER} and ChannelFinder ${CF_VER} installed in $SERVICES_DIR!"
echo "    Start/check all services with: $SCRIPT_DIR/start_all_services.sh"
