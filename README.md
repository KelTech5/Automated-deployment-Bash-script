# Automated-deployment-Bash-script
an automated deployment bash script use to automate deploying of web app to a remote server
# Automated Deployment Script for Dockerized Applications

A robust, production-grade Bash script that automates the complete deployment pipeline for Dockerized applications on remote Linux servers.

## 🚀 Features

- **Complete Automation**: End-to-end deployment from repository to production
- **Error Handling**: Comprehensive error checking with meaningful exit codes
- **Logging**: Detailed timestamped logs for debugging and auditing
- **Validation**: Input validation for all user parameters
- **Idempotency**: Safe to re-run without breaking existing deployments
- **Cleanup Mode**: Optional flag to remove all deployed resources
- **POSIX Compliant**: Works across different Unix-like systems

## 📋 Prerequisites

### Local Machine
- Bash 4.0 or higher
- Git
- SSH client
- rsync

### Remote Server
- Ubuntu/Debian-based Linux distribution
- SSH access with key-based authentication
- Sudo privileges for the deployment user

## 🔧 Installation

1. Clone or download the script:
```bash
wget https://github.com/yourusername/yourrepo/deploy.sh
chmod +x deploy.sh
```

2. Ensure your SSH key has correct permissions:
```bash
chmod 600 /path/to/your/ssh-key
```

## 📖 Usage

### Basic Deployment

Run the script and follow the interactive prompts:

```bash
./deploy.sh
```

You'll be prompted to enter:
1. **Git Repository URL**: Full HTTPS URL of your repository
2. **Personal Access Token (PAT)**: GitHub/GitLab access token
3. **Branch Name**: Target branch (default: main)
4. **SSH Username**: Remote server username
5. **Server IP Address**: Remote server IP
6. **SSH Key Path**: Path to your private SSH key
7. **Application Port**: Internal container port

### Cleanup Mode

To remove all deployed resources:

```bash
./deploy.sh --cleanup
```

## 🔐 Setting Up Personal Access Token (PAT)

### GitHub
1. Go to Settings → Developer settings → Personal access tokens → Tokens (classic)
2. Click "Generate new token (classic)"
3. Select scopes: `repo` (for private repos) or `public_repo` (for public repos)
4. Generate and copy the token

### GitLab
1. Go to User Settings → Access Tokens
2. Create a token with `read_repository` scope
3. Copy the token

## 🛠️ What the Script Does

### Stage 1: Parameter Collection
- Validates all user inputs
- Ensures URLs, IPs, and ports are correctly formatted
- Verifies SSH key file exists

### Stage 2: Repository Cloning
- Authenticates with PAT
- Clones repository or pulls latest changes
- Switches to specified branch

### Stage 3: Project Verification
- Checks for Dockerfile or docker-compose.yml
- Validates project structure

### Stage 4: SSH Connection Test
- Tests connectivity to remote server
- Validates SSH credentials

### Stage 5: Remote Environment Preparation
- Updates system packages
- Installs Docker, Docker Compose, and Nginx
- Configures services and permissions
- Enables automatic service startup

### Stage 6: Application Deployment
- Transfers files via rsync
- Stops old containers gracefully
- Builds and runs new containers
- Validates container health

### Stage 7: Nginx Configuration
- Creates reverse proxy configuration
- Sets up proper headers and WebSocket support
- Tests and reloads Nginx

### Stage 8: Deployment Validation
- Confirms Docker service status
- Checks container health
- Verifies Nginx functionality
- Tests application endpoint

## 📝 Exit Codes

| Code | Description |
|------|-------------|
| 0 | Success |
| 10 | Empty PAT |
| 11 | Empty SSH username |
| 20 | Failed to fetch repository |
| 21 | Failed to checkout branch |
| 22 | Failed to pull changes |
| 23 | Failed to clone repository |
| 30 | No Dockerfile or docker-compose.yml found |
| 40 | SSH connection failed |
| 50 | Remote environment preparation failed |
| 60 | File transfer failed |
| 61 | Application deployment failed |
| 70 | Nginx configuration failed |
| 80 | Docker service not running |
| 81 | Container not running |
| 82 | Nginx not running |

## 📊 Logging

All operations are logged to timestamped files:
- Format: `deploy_YYYYMMDD_HHMMSS.log`
- Location: Same directory as the script
- Contains: Timestamps, log levels, and detailed messages

## 🔄 Idempotency

The script is designed to be safely re-run:
- Existing repositories are updated, not re-cloned
- Old containers are gracefully stopped before new deployment
- Nginx configurations are overwritten, not duplicated
- No duplicate Docker networks or volumes

## 🧹 Cleanup

The `--cleanup` flag removes:
- All Docker containers for the project
- Docker images for the project
- Nginx configuration files
- Deployment directory on remote server

## 🔒 Security Best Practices

1. **Never commit your PAT** to version control
2. Use **SSH keys** instead of passwords
3. Ensure SSH keys have **600 permissions**
4. Use **strong PATs** with minimal required scopes
5. Regularly **rotate your tokens**
6. Consider using **environment variables** for sensitive data

## 🐛 Troubleshooting

### SSH Connection Fails
- Verify SSH key path is correct
- Check SSH key permissions (should be 600)
- Ensure server allows key-based authentication
- Try manual SSH: `ssh -i /path/to/key user@ip`

### Docker Container Won't Start
- Check container logs on remote server: `docker logs <container-name>`
- Verify Dockerfile/docker-compose.yml syntax
- Ensure port is not already in use

### Nginx Returns 502 Bad Gateway
- Verify application is running: `docker ps`
- Check application logs
- Ensure application port matches configuration
- Test direct access: `curl http://localhost:<port>`

### Repository Clone Fails
- Verify PAT has correct permissions
- Check repository URL is correct
- Ensure branch name exists

## 📦 Example Project Structure

```
your-app/
├── Dockerfile
├── docker-compose.yml (optional)
├── src/
│   └── app.py
├── requirements.txt
└── README.md
```

