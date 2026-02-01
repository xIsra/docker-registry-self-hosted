# Docker Registry Self-Hosted

One-liner installation for a self-hosted Docker registry with authentication, SSL, web UI, and easy management.

**Features:**

- Docker Registry v2 with htpasswd authentication
- Beautiful Web UI ([joxit/docker-registry-ui](https://github.com/Joxit/docker-registry-ui))
- Automatic SSL via Let's Encrypt
- Simple CLI for management
- Garbage collection for cleaning up deleted images

## Quick Install

```bash
curl -sSL https://raw.githubusercontent.com/xisra/docker-registry-self-hosted/main/install.sh | sudo bash
```

## Prerequisites

- Ubuntu/Debian VM with root access
- Docker & Docker Compose installed
- Domain pointing to your VM (e.g., `registry.example.com`)
- Ports 80 and 443 open

### Install Dependencies

```bash
# Docker
sudo snap install docker

# htpasswd for user management
sudo apt install apache2-utils
```

## Usage

After installation, the `docker-registry` command is available:

```bash
# Start the registry
docker-registry start

# Stop the registry
docker-registry stop

# Check status
docker-registry status

# View logs
docker-registry logs
```

## User Management

```bash
# Create a new user (for CI/CD pipelines)
docker-registry generate-user ci-bot

# List all users
docker-registry list-users

# Delete a user
docker-registry delete-user ci-bot
```

## SSL Setup

If you don't have SSL certificates, use Let's Encrypt:

```bash
docker-registry setup-ssl
```

Or manually copy your certificates to:

- `/opt/docker-registry/nginx/certs/fullchain.pem`
- `/opt/docker-registry/nginx/certs/privkey.pem`

## Web UI

After starting the registry, access the web UI at `https://registry.example.com`. Features:

- Browse all repositories and tags
- View image layers and content digests
- Delete images (run `docker-registry gc` after to reclaim space)
- Dark/light theme support
- Filter and search images

## Using the Registry

### Login

```bash
docker login registry.example.com
```

### Push an Image

```bash
docker tag myapp:latest registry.example.com/myapp:latest
docker push registry.example.com/myapp:latest
```

### Pull an Image

```bash
docker pull registry.example.com/myapp:latest
```

## CI/CD Integration

Generate a dedicated CI user:

```bash
docker-registry generate-user github-actions
```

Use in GitHub Actions:

```yaml
- name: Login to Registry
  run: echo "${{ secrets.REGISTRY_PASSWORD }}" | docker login registry.example.com -u github-actions --password-stdin

- name: Push Image
  run: |
    docker build -t registry.example.com/myapp:${{ github.sha }} .
    docker push registry.example.com/myapp:${{ github.sha }}
```

## Configuration

All files are stored in `/opt/docker-registry/`:

```
/opt/docker-registry/
├── .env                      # Configuration (domain, etc.)
├── compose.yaml              # Docker Compose config
├── nginx/
│   ├── nginx.conf           # NGINX config (TLS termination)
│   └── certs/               # SSL certificates
│       ├── fullchain.pem
│       └── privkey.pem
└── registry/
    ├── registry.password    # User credentials (htpasswd)
    └── data/                # Image storage
```

### Services

| Container               | Port            | Description               |
| ----------------------- | --------------- | ------------------------- |
| `docker-registry`       | 5000 (internal) | Docker Registry v2        |
| `docker-registry-ui`    | 80 (internal)   | Web UI                    |
| `docker-registry-nginx` | 80, 443         | TLS termination & routing |

## Commands Reference

| Command                                       | Description                                          |
| --------------------------------------------- | ---------------------------------------------------- |
| `docker-registry start`                       | Start the registry                                   |
| `docker-registry stop`                        | Stop the registry                                    |
| `docker-registry restart`                     | Restart the registry                                 |
| `docker-registry status`                      | Show status and storage                              |
| `docker-registry logs`                        | Follow logs                                          |
| `docker-registry logs registry`               | Follow registry logs only                            |
| `docker-registry logs ui`                     | Follow UI logs only                                  |
| `docker-registry generate-user <name>`        | Create user with auto-generated password             |
| `docker-registry generate-user <name> <pass>` | Create user with specific password                   |
| `docker-registry list-users`                  | List all users                                       |
| `docker-registry delete-user <name>`          | Remove a user                                        |
| `docker-registry gc`                          | Run garbage collection (after deleting images in UI) |
| `docker-registry setup-ssl`                   | Get Let's Encrypt certificate                        |
| `docker-registry info`                        | Show login/push/pull commands                        |

## Troubleshooting

### Certificate errors

```bash
docker-registry setup-ssl
docker-registry restart
```

### Check if registry is healthy

```bash
curl -k https://registry.example.com/v2/
# Should return: {}
```

### View storage usage

```bash
docker-registry status
```

### Images still showing after deletion

When you delete images in the UI, only the references are removed. Run garbage collection to reclaim disk space:

```bash
docker-registry gc
```

### UI shows no images but they exist

Make sure `REGISTRY_SECURED=true` in compose.yaml if using basic auth. The UI needs to know authentication is required.

## Uninstall

```bash
docker-registry stop
sudo rm -rf /opt/docker-registry
sudo rm /usr/local/bin/docker-registry
```

## Credits

- Based on [How to Self-host a Container Registry](https://www.freecodecamp.org/news/how-to-self-host-a-container-registry/) by Alex Pliutau
- Web UI: [joxit/docker-registry-ui](https://github.com/Joxit/docker-registry-ui)
