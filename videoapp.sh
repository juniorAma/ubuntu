#!/bin/bash

# ===================================
# SCRIPT DE INSTALAÇÃO AUTOMÁTICA
# Sistema de Vídeos JWT Seguro
# ===================================

set -e  # Parar em caso de erro

# Cores para output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Funções de log
log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }

# Verificar se é root
if [[ $EUID -eq 0 ]]; then
   log_error "Este script não deve ser executado como root!"
fi

log_info "🚀 Iniciando instalação do Sistema de Vídeos JWT Seguro..."

# ===================================
# PASSO 1: VERIFICAR SISTEMA
# ===================================
log_info "📋 Verificando sistema operacional..."

if command -v apt &> /dev/null; then
    DISTRO="debian"
    UPDATE_CMD="sudo apt update && sudo apt upgrade -y"
    INSTALL_CMD="sudo apt install -y"
elif command -v yum &> /dev/null; then
    DISTRO="rhel"
    UPDATE_CMD="sudo yum update -y"
    INSTALL_CMD="sudo yum install -y"
elif command -v dnf &> /dev/null; then
    DISTRO="fedora"
    UPDATE_CMD="sudo dnf update -y"
    INSTALL_CMD="sudo dnf install -y"
else
    log_error "Sistema operacional não suportado. Use Ubuntu, Debian, CentOS ou Fedora."
fi

log_success "Sistema detectado: $DISTRO"

# ===================================
# PASSO 2: ATUALIZAR SISTEMA
# ===================================
log_info "🔄 Atualizando sistema..."
$UPDATE_CMD || log_warning "Falha ao atualizar sistema (continuando...)"

# ===================================
# PASSO 3: INSTALAR DEPENDÊNCIAS
# ===================================
log_info "📦 Instalando dependências..."
$INSTALL_CMD curl wget git nano htop unzip openssl ca-certificates

# ===================================
# PASSO 4: INSTALAR DOCKER
# ===================================
if command -v docker &> /dev/null; then
    log_success "Docker já está instalado: $(docker --version)"
else
    log_info "🐳 Instalando Docker..."
    curl -fsSL https://get.docker.com -o get-docker.sh
    sudo sh get-docker.sh
    rm get-docker.sh
    
    # Adicionar usuário ao grupo docker
    sudo usermod -aG docker $USER
    log_success "Docker instalado com sucesso!"
fi

# ===================================
# PASSO 5: INSTALAR DOCKER COMPOSE
# ===================================
if command -v docker-compose &> /dev/null; then
    log_success "Docker Compose já está instalado: $(docker-compose --version)"
else
    log_info "🔧 Instalando Docker Compose..."
    sudo curl -L "https://github.com/docker/compose/releases/latest/download/docker-compose-$(uname -s)-$(uname -m)" -o /usr/local/bin/docker-compose
    sudo chmod +x /usr/local/bin/docker-compose
    log_success "Docker Compose instalado com sucesso!"
fi

# ===================================
# PASSO 6: CRIAR ESTRUTURA DE DIRETÓRIOS
# ===================================
log_info "📁 Criando estrutura de diretórios..."

PROJECT_DIR="$HOME/videoapp-seguro"
mkdir -p "$PROJECT_DIR"
cd "$PROJECT_DIR"

mkdir -p {ssl/{mongodb,nginx,app,letsencrypt,www},nginx/sites-enabled,scripts,data/mongodb,logs,uploads,backups}

log_success "Estrutura criada em: $PROJECT_DIR"

# ===================================
# PASSO 7: GERAR CERTIFICADOS SSL
# ===================================
log_info "🔐 Gerando certificados SSL..."

# MongoDB SSL
cd ssl/mongodb
log_info "Gerando certificados MongoDB..."

# CA
openssl genrsa -out ca.key 4096 2>/dev/null
openssl req -new -x509 -days 3650 -key ca.key -out ca.pem -subj "/C=BR/ST=RJ/L=Niteroi/O=VideoApp/CN=VideoApp-CA" 2>/dev/null

# Servidor MongoDB
openssl genrsa -out mongodb.key 4096 2>/dev/null
openssl req -new -key mongodb.key -out mongodb.csr -subj "/C=BR/ST=RJ/L=Niteroi/O=VideoApp/CN=mongodb" 2>/dev/null
openssl x509 -req -in mongodb.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out mongodb.crt -days 365 2>/dev/null
cat mongodb.crt mongodb.key > mongodb.pem

# Cliente
openssl genrsa -out client.key 4096 2>/dev/null
openssl req -new -key client.key -out client.csr -subj "/C=BR/ST=RJ/L=Niteroi/O=VideoApp/CN=client" 2>/dev/null
openssl x509 -req -in client.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out client.crt -days 365 2>/dev/null
cat client.crt client.key > client.pem

# Replica set key
openssl rand -base64 756 > replica.key

# Permissões
chmod 644 *.pem *.crt
chmod 600 *.key replica.key
rm *.csr

# App SSL
cd ../app
cp ../mongodb/ca.pem .
cp ../mongodb/client.pem .
chmod 644 *.pem

# Nginx SSL (temporário)
cd ../nginx
openssl req -x509 -nodes -days 365 -newkey rsa:2048 -keyout key.pem -out cert.pem -subj "/C=BR/ST=RJ/L=Niteroi/O=VideoApp/CN=localhost" 2>/dev/null
cp cert.pem ca.pem
chmod 644 *.pem
chmod 600 key.pem

cd "$PROJECT_DIR"
log_success "Certificados SSL gerados com sucesso!"

# ===================================
# PASSO 8: GERAR SENHAS SEGURAS
# ===================================
log_info "🔑 Gerando senhas seguras..."

MONGO_ROOT_PASS=$(openssl rand -base64 32)
MONGO_APP_PASS=$(openssl rand -base64 32)
JWT_SECRET=$(openssl rand -base64 64)
CSRF_SECRET=$(openssl rand -base64 32)
COOKIE_SECRET=$(openssl rand -base64 32)

# Salvar senhas em arquivo temporário para o usuário
cat > senhas-geradas.txt << EOF
===================================
SENHAS GERADAS AUTOMATICAMENTE
SALVE ESTE ARQUIVO EM LOCAL SEGURO!
===================================

MongoDB Root Password: $MONGO_ROOT_PASS
MongoDB App Password:  $MONGO_APP_PASS
JWT Secret:           $JWT_SECRET
CSRF Secret:          $CSRF_SECRET
Cookie Secret:        $COOKIE_SECRET

Data de Geração: $(date)
===================================
EOF

chmod 600 senhas-geradas.txt

# ===================================
# PASSO 9: CRIAR ARQUIVO .ENV
# ===================================
log_info "⚙️ Criando arquivo de configuração..."

cat > .env << EOF
# ===================================
# VARIÁVEIS DE AMBIENTE - PRODUÇÃO
# Gerado automaticamente em $(date)
# ===================================

# MongoDB
MONGO_ROOT_USERNAME=admin
MONGO_ROOT_PASSWORD=$MONGO_ROOT_PASS
MONGO_APP_USERNAME=videoapp
MONGO_APP_PASSWORD=$MONGO_APP_PASS

# JWT
JWT_SECRET=$JWT_SECRET
JWT_EXPIRES_IN=3600

# CSRF
CSRF_SECRET=$CSRF_SECRET

# Cookies
COOKIE_SECRET=$COOKIE_SECRET

# SSL/Domain
DOMAIN_NAME=localhost
SSL_EMAIL=admin@localhost

# Aplicação
NODE_ENV=production
LOG_LEVEL=info
PORT=3000

# Rate Limiting
RATE_LIMIT_WINDOW=900000
RATE_LIMIT_MAX=100

# Bcrypt
BCRYPT_ROUNDS=12
EOF

chmod 600 .env

# ===================================
# PASSO 10: CRIAR SCRIPT MONGO INIT
# ===================================
cat > scripts/init-mongo.js << EOF
// Inicialização automática do MongoDB
use admin

db.createUser({
  user: "videoapp",
  pwd: "$MONGO_APP_PASS",
  roles: [
    { role: "readWrite", db: "videoapp" },
    { role: "dbOwner", db: "videoapp" }
  ]
});

use videoapp

// Criar índices
db.users.createIndex({ "username": 1 }, { unique: true });
db.videos.createIndex({ "youtubeId": 1 }, { unique: true });
db.sessions.createIndex({ "expiresAt": 1 }, { expireAfterSeconds: 0 });

print("✅ Usuário videoapp e índices criados com sucesso!");
EOF

# ===================================
# PASSO 11: CRIAR ARQUIVOS BASE
# ===================================
log_info "📝 Criando arquivos base..."

# Package.json básico se não existir
if [ ! -f "package.json" ]; then
cat > package.json << 'EOF'
{
  "name": "videoapp-jwt-secure",
  "version": "3.0.0",
  "description": "Sistema de Vídeos com Autenticação JWT Segura",
  "main": "server.js",
  "scripts": {
    "start": "node server.js",
    "dev": "nodemon server.js",
    "test": "echo \"No tests specified\" && exit 0"
  },
  "dependencies": {
    "express": "^4.18.2",
    "bcrypt": "^5.1.1",
    "jsonwebtoken": "^9.0.2",
    "helmet": "^7.0.0",
    "express-rate-limit": "^6.10.0",
    "express-validator": "^7.0.1",
    "cookie-parser": "^1.4.6",
    "cors": "^2.8.5",
    "mongoose": "^7.5.0",
    "dotenv": "^16.3.1"
  },
  "engines": {
    "node": ">=18.0.0"
  }
}
EOF
fi

# Script de verificação do sistema
cat > check-system.sh << 'EOF'
#!/bin/bash

echo "=== VERIFICAÇÃO DO SISTEMA ==="
echo "Docker: $(docker --version 2>/dev/null || echo 'NÃO INSTALADO')"
echo "Docker Compose: $(docker-compose --version 2>/dev/null || echo 'NÃO INSTALADO')"
echo "Node.js: $(node --version 2>/dev/null || echo 'NÃO DISPONÍVEL NO HOST')"
echo "OpenSSL: $(openssl version 2>/dev/null || echo 'NÃO INSTALADO')"
echo "Sistema: $(lsb_release -d 2>/dev/null | cut -f2 || uname -a)"
echo "Memória: $(free -h | grep Mem || echo 'N/A')"
echo "Disco: $(df -h . | tail -1 || echo 'N/A')"
echo "=============================="

if [ -f ".env" ]; then
    echo "✅ Arquivo .env configurado"
else
    echo "❌ Arquivo .env não encontrado"
fi

if [ -d "ssl/mongodb" ] && [ -f "ssl/mongodb/mongodb.pem" ]; then
    echo "✅ Certificados SSL configurados"
else
    echo "❌ Certificados SSL não encontrados"
fi

if command -v docker &> /dev/null && command -v docker-compose &> /dev/null; then
    echo "✅ Docker e Docker Compose prontos"
    
    if docker-compose config &>/dev/null; then
        echo "✅ docker-compose.yml válido"
    else
        echo "❌ docker-compose.yml inválido ou não encontrado"
    fi
else
    echo "❌ Docker ou Docker Compose não disponíveis"
fi
EOF

chmod +x check-system.sh

# ===================================
# PASSO 12: INFORMAÇÕES FINAIS
# ===================================
log_success "🎉 Instalação básica concluída com sucesso!"

echo ""
echo "====================================="
echo "🚀 PRÓXIMOS PASSOS NECESSÁRIOS:"
echo "====================================="
echo "1. 📝 Copie seus arquivos de código:"
echo "   - server.js (seu código principal)"
echo "   - Outros arquivos da aplicação"
echo ""
echo "2. 🐳 Copie os arquivos Docker:"
echo "   - docker-compose.yml"
echo "   - Dockerfile"
echo "   - nginx/nginx.conf"
echo ""
echo "3. 🚀 Execute a aplicação:"
echo "   cd $PROJECT_DIR"
echo "   docker-compose up -d"
echo ""
echo "====================================="
echo "📁 LOCALIZAÇÃO DO PROJETO:"
echo "$PROJECT_DIR"
echo ""
echo "🔑 SENHAS SALVAS EM:"
echo "$PROJECT_DIR/senhas-geradas.txt"
echo ""
echo "🔍 VERIFICAR SISTEMA:"
echo "$PROJECT_DIR/check-system.sh"
echo "====================================="

# Verificar se precisa de novo login para o grupo docker
if ! groups | grep -q docker; then
    log_warning "⚠️  IMPORTANTE: Faça logout e login novamente para ativar o grupo docker"
    log_warning "   OU execute: newgrp docker"
fi

log_success "✅ Script de instalação concluído!"
