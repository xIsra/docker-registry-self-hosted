#!/bin/bash
set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

INSTALL_DIR="/opt/docker-registry"
BIN_PATH="/usr/local/bin/docker-registry"

echo -e "${BLUE}╔══════════════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║        Docker Registry Self-Hosted Installer                 ║${NC}"
echo -e "${BLUE}╚══════════════════════════════════════════════════════════════╝${NC}"
echo

# Check if running as root
if [ "$EUID" -ne 0 ]; then
    echo -e "${RED}Error: Please run as root (sudo)${NC}"
    exit 1
fi

# Check dependencies
check_dependency() {
    if ! command -v "$1" &> /dev/null; then
        echo -e "${RED}Error: $1 is not installed${NC}"
        echo -e "Install it with: ${YELLOW}$2${NC}"
        exit 1
    fi
}

echo -e "${YELLOW}Checking dependencies...${NC}"
check_dependency docker "snap install docker OR apt install docker.io"
check_dependency docker-compose "snap install docker OR apt install docker-compose"
check_dependency htpasswd "apt install apache2-utils"
check_dependency openssl "apt install openssl"

echo -e "${GREEN}✓ All dependencies satisfied${NC}"
echo

# Collect configuration
echo -e "${YELLOW}Configuration${NC}"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

read -p "Enter your registry domain (e.g., registry.example.com): " DOMAIN
if [ -z "$DOMAIN" ]; then
    echo -e "${RED}Error: Domain is required${NC}"
    exit 1
fi

read -p "Enter admin username: " ADMIN_USER
if [ -z "$ADMIN_USER" ]; then
    ADMIN_USER="admin"
fi

read -sp "Enter admin password: " ADMIN_PASS
echo
if [ -z "$ADMIN_PASS" ]; then
    ADMIN_PASS=$(openssl rand -base64 12)
    echo -e "${YELLOW}Generated password: ${GREEN}$ADMIN_PASS${NC}"
fi

echo
read -p "Do you have SSL certificates ready? (y/n): " HAS_CERTS

# Create installation directory
echo
echo -e "${YELLOW}Installing to ${INSTALL_DIR}...${NC}"
mkdir -p "$INSTALL_DIR"
mkdir -p "$INSTALL_DIR/registry/data"
mkdir -p "$INSTALL_DIR/nginx/certs"

# Save configuration
cat > "$INSTALL_DIR/.env" << EOF
REGISTRY_DOMAIN=$DOMAIN
INSTALL_DIR=$INSTALL_DIR
EOF

# Create htpasswd file with admin user
htpasswd -Bbn "$ADMIN_USER" "$ADMIN_PASS" > "$INSTALL_DIR/registry/registry.password"
echo -e "${GREEN}✓ Created admin user: $ADMIN_USER${NC}"

# Create compose.yaml
cat > "$INSTALL_DIR/compose.yaml" << 'EOF'
services:
  registry:
    image: registry:2.8
    container_name: docker-registry
    restart: unless-stopped
    environment:
      REGISTRY_AUTH: htpasswd
      REGISTRY_AUTH_HTPASSWD_REALM: Registry Realm
      REGISTRY_AUTH_HTPASSWD_PATH: /auth/registry.password
      REGISTRY_STORAGE_FILESYSTEM_ROOTDIRECTORY: /data
      REGISTRY_STORAGE_DELETE_ENABLED: "true"
    volumes:
      - ./registry/registry.password:/auth/registry.password:ro
      - ./registry/data:/data
    networks:
      - registry-net

  ui:
    image: joxit/docker-registry-ui:latest
    container_name: docker-registry-ui
    restart: unless-stopped
    depends_on:
      - registry
    environment:
      - SINGLE_REGISTRY=true
      - REGISTRY_TITLE=Docker Registry
      - DELETE_IMAGES=true
      - SHOW_CONTENT_DIGEST=true
      - NGINX_PROXY_PASS_URL=http://registry:5000
      - SHOW_CATALOG_NB_TAGS=true
      - CATALOG_MIN_BRANCHES=1
      - CATALOG_MAX_BRANCHES=1
      - TAGLIST_PAGE_SIZE=100
      - REGISTRY_SECURED=true
      - CATALOG_ELEMENTS_LIMIT=1000
      - THEME=auto
    networks:
      - registry-net

  nginx:
    image: nginx:latest
    container_name: docker-registry-nginx
    restart: unless-stopped
    depends_on:
      - registry
      - ui
    volumes:
      - ./nginx/nginx.conf:/etc/nginx/nginx.conf:ro
      - ./nginx/certs:/etc/nginx/certs:ro
    ports:
      - "443:443"
      - "80:80"
    networks:
      - registry-net

networks:
  registry-net:
    driver: bridge
EOF

# Create nginx.conf with domain substitution
cat > "$INSTALL_DIR/nginx/nginx.conf" << EOF
worker_processes auto;

events {
    worker_connections 1024;
}

http {
    upstream registry {
        server registry:5000;
    }

    upstream ui {
        server ui:80;
    }

    # Redirect HTTP to HTTPS
    server {
        listen 80;
        server_name $DOMAIN;
        return 301 https://\$host\$request_uri;
    }

    server {
        server_name $DOMAIN;
        listen 443 ssl;

        ssl_certificate /etc/nginx/certs/fullchain.pem;
        ssl_certificate_key /etc/nginx/certs/privkey.pem;
        ssl_protocols TLSv1.2 TLSv1.3;
        ssl_ciphers HIGH:!aNULL:!MD5;

        # Disable size limit for image uploads
        client_max_body_size 0;

        # Required for docker client
        chunked_transfer_encoding on;

        # Docker Registry API - direct to registry for docker push/pull
        location /v2/ {
            proxy_pass http://registry;
            proxy_set_header Host \$http_host;
            proxy_set_header X-Real-IP \$remote_addr;
            proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto \$scheme;
            proxy_read_timeout 900;
            proxy_buffering off;
        }

        # Web UI - everything else goes to the UI
        location / {
            proxy_pass http://ui;
            proxy_set_header Host \$http_host;
            proxy_set_header X-Real-IP \$remote_addr;
            proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto \$scheme;
        }
    }
}
EOF

# Create the docker-registry CLI tool
cat > "$INSTALL_DIR/docker-registry-cli" << 'EOFCLI'
#!/bin/bash
set -e

INSTALL_DIR="/opt/docker-registry"
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Load config
if [ -f "$INSTALL_DIR/.env" ]; then
    source "$INSTALL_DIR/.env"
fi

show_help() {
    echo -e "${BLUE}Docker Registry CLI${NC}"
    echo
    echo "Usage: docker-registry <command> [options]"
    echo
    echo "Commands:"
    echo "  start              Start the registry"
    echo "  stop               Stop the registry"
    echo "  restart            Restart the registry"
    echo "  status             Show registry status"
    echo "  logs               Show registry logs"
    echo "  generate-user      Create a new registry user"
    echo "  list-users         List all registry users"
    echo "  delete-user        Delete a registry user"
    echo "  gc                 Run garbage collection (after deleting images)"
    echo "  setup-ssl          Setup SSL with Let's Encrypt"
    echo "  info               Show registry info and login command"
    echo
}

cmd_start() {
    echo -e "${YELLOW}Starting Docker Registry...${NC}"
    cd "$INSTALL_DIR"
    docker-compose up -d
    echo -e "${GREEN}✓ Registry started${NC}"
    echo
    echo -e "Web UI:      ${BLUE}https://$REGISTRY_DOMAIN${NC}"
    echo -e "Docker login: ${BLUE}docker login $REGISTRY_DOMAIN${NC}"
}

cmd_stop() {
    echo -e "${YELLOW}Stopping Docker Registry...${NC}"
    cd "$INSTALL_DIR"
    docker-compose down
    echo -e "${GREEN}✓ Registry stopped${NC}"
}

cmd_restart() {
    cmd_stop
    cmd_start
}

cmd_status() {
    echo -e "${BLUE}Docker Registry Status${NC}"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    cd "$INSTALL_DIR"
    docker-compose ps
    echo
    echo -e "${YELLOW}Storage usage:${NC}"
    du -sh "$INSTALL_DIR/registry/data" 2>/dev/null || echo "No data yet"
}

cmd_logs() {
    cd "$INSTALL_DIR"
    docker-compose logs -f "${1:-}"
}

cmd_generate_user() {
    local username="$1"
    local password="$2"
    
    if [ -z "$username" ]; then
        read -p "Username: " username
    fi
    
    if [ -z "$password" ]; then
        read -sp "Password (leave empty to auto-generate): " password
        echo
        if [ -z "$password" ]; then
            password=$(openssl rand -base64 16)
            echo -e "${YELLOW}Generated password: ${GREEN}$password${NC}"
        fi
    fi
    
    htpasswd -Bb "$INSTALL_DIR/registry/registry.password" "$username" "$password"
    echo -e "${GREEN}✓ User '$username' created${NC}"
    echo
    echo -e "${YELLOW}For CI/CD, use these credentials:${NC}"
    echo -e "  Registry: ${BLUE}$REGISTRY_DOMAIN${NC}"
    echo -e "  Username: ${BLUE}$username${NC}"
    echo -e "  Password: ${BLUE}$password${NC}"
    echo
    echo -e "${YELLOW}Docker login command:${NC}"
    echo -e "  ${BLUE}echo '$password' | docker login $REGISTRY_DOMAIN -u $username --password-stdin${NC}"
}

cmd_list_users() {
    echo -e "${BLUE}Registry Users${NC}"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    if [ -f "$INSTALL_DIR/registry/registry.password" ]; then
        cut -d: -f1 "$INSTALL_DIR/registry/registry.password"
    else
        echo "No users found"
    fi
}

cmd_delete_user() {
    local username="$1"
    if [ -z "$username" ]; then
        read -p "Username to delete: " username
    fi
    
    if htpasswd -D "$INSTALL_DIR/registry/registry.password" "$username" 2>/dev/null; then
        echo -e "${GREEN}✓ User '$username' deleted${NC}"
    else
        echo -e "${RED}User '$username' not found${NC}"
    fi
}

cmd_gc() {
    echo -e "${YELLOW}Running garbage collection...${NC}"
    echo -e "${BLUE}This will remove unreferenced blobs (deleted images)${NC}"
    cd "$INSTALL_DIR"
    docker exec docker-registry registry garbage-collect /etc/docker/registry/config.yml
    echo -e "${GREEN}✓ Garbage collection complete${NC}"
    echo
    echo -e "${YELLOW}Storage usage:${NC}"
    du -sh "$INSTALL_DIR/registry/data" 2>/dev/null || echo "No data yet"
}

cmd_setup_ssl() {
    echo -e "${YELLOW}Setting up SSL with Let's Encrypt...${NC}"
    
    if ! command -v certbot &> /dev/null; then
        echo -e "${YELLOW}Installing certbot...${NC}"
        apt update && apt install -y certbot
    fi
    
    # Stop nginx if running to free port 80
    cd "$INSTALL_DIR"
    docker-compose stop nginx 2>/dev/null || true
    
    echo -e "${YELLOW}Obtaining certificate for $REGISTRY_DOMAIN...${NC}"
    certbot certonly --standalone -d "$REGISTRY_DOMAIN" --non-interactive --agree-tos --email "admin@$REGISTRY_DOMAIN" || {
        echo -e "${RED}Failed to obtain certificate. Make sure:${NC}"
        echo "  1. DNS for $REGISTRY_DOMAIN points to this server"
        echo "  2. Port 80 is open in firewall"
        exit 1
    }
    
    # Copy certificates
    cp "/etc/letsencrypt/live/$REGISTRY_DOMAIN/fullchain.pem" "$INSTALL_DIR/nginx/certs/"
    cp "/etc/letsencrypt/live/$REGISTRY_DOMAIN/privkey.pem" "$INSTALL_DIR/nginx/certs/"
    
    echo -e "${GREEN}✓ SSL certificates installed${NC}"
    
    # Setup auto-renewal cron
    cat > /etc/cron.d/docker-registry-ssl << EOFCRON
0 0 1 * * root certbot renew --quiet && cp /etc/letsencrypt/live/$REGISTRY_DOMAIN/*.pem $INSTALL_DIR/nginx/certs/ && docker restart docker-registry-nginx
EOFCRON
    
    echo -e "${GREEN}✓ Auto-renewal configured${NC}"
}

cmd_info() {
    echo -e "${BLUE}Docker Registry Info${NC}"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo -e "Domain:      ${GREEN}$REGISTRY_DOMAIN${NC}"
    echo -e "Install Dir: ${GREEN}$INSTALL_DIR${NC}"
    echo
    echo -e "${YELLOW}Web UI:${NC}"
    echo -e "  https://$REGISTRY_DOMAIN"
    echo
    echo -e "${YELLOW}Docker Login:${NC}"
    echo -e "  docker login $REGISTRY_DOMAIN"
    echo
    echo -e "${YELLOW}Push an image:${NC}"
    echo -e "  docker tag myimage:latest $REGISTRY_DOMAIN/myimage:latest"
    echo -e "  docker push $REGISTRY_DOMAIN/myimage:latest"
    echo
    echo -e "${YELLOW}Pull an image:${NC}"
    echo -e "  docker pull $REGISTRY_DOMAIN/myimage:latest"
    echo
    echo -e "${YELLOW}After deleting images in UI:${NC}"
    echo -e "  docker-registry gc"
}

# Main command router
case "${1:-}" in
    start)
        cmd_start
        ;;
    stop)
        cmd_stop
        ;;
    restart)
        cmd_restart
        ;;
    status)
        cmd_status
        ;;
    logs)
        cmd_logs "$2"
        ;;
    generate-user)
        cmd_generate_user "$2" "$3"
        ;;
    list-users)
        cmd_list_users
        ;;
    delete-user)
        cmd_delete_user "$2"
        ;;
    gc)
        cmd_gc
        ;;
    setup-ssl)
        cmd_setup_ssl
        ;;
    info)
        cmd_info
        ;;
    help|--help|-h|"")
        show_help
        ;;
    *)
        echo -e "${RED}Unknown command: $1${NC}"
        show_help
        exit 1
        ;;
esac
EOFCLI

chmod +x "$INSTALL_DIR/docker-registry-cli"

# Create symlink to /usr/local/bin
ln -sf "$INSTALL_DIR/docker-registry-cli" "$BIN_PATH"
echo -e "${GREEN}✓ Installed 'docker-registry' command${NC}"

# Handle SSL certificates
echo
if [ "$HAS_CERTS" = "y" ] || [ "$HAS_CERTS" = "Y" ]; then
    echo -e "${YELLOW}Please copy your SSL certificates to:${NC}"
    echo "  $INSTALL_DIR/nginx/certs/fullchain.pem"
    echo "  $INSTALL_DIR/nginx/certs/privkey.pem"
    echo
    echo -e "Then run: ${BLUE}docker-registry start${NC}"
else
    echo -e "${YELLOW}Setting up SSL with Let's Encrypt...${NC}"
    echo -e "Run: ${BLUE}docker-registry setup-ssl${NC}"
    echo -e "Then: ${BLUE}docker-registry start${NC}"
fi

echo
echo -e "${GREEN}╔══════════════════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║              Installation Complete!                          ║${NC}"
echo -e "${GREEN}╚══════════════════════════════════════════════════════════════╝${NC}"
echo
echo -e "${YELLOW}Quick Start:${NC}"
echo "  1. Setup SSL:       docker-registry setup-ssl"
echo "  2. Start registry:  docker-registry start"
echo "  3. Check status:    docker-registry status"
echo
echo -e "${YELLOW}Access:${NC}"
echo -e "  Web UI:       ${BLUE}https://$DOMAIN${NC}"
echo -e "  Docker login: ${BLUE}docker login $DOMAIN${NC}"
echo
echo -e "${YELLOW}Create CI user:${NC}"
echo "  docker-registry generate-user ci-bot"
echo
echo -e "${YELLOW}Admin credentials:${NC}"
echo -e "  Username: ${GREEN}$ADMIN_USER${NC}"
echo -e "  Domain:   ${GREEN}$DOMAIN${NC}"
echo
