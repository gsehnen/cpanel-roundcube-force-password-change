#!/bin/bash
# Instala/reaplica o plugin force_password_change no Roundcube do cPanel
# Seguro para rodar várias vezes, é chamado automaticamente pelo /scripts/postupcp
# depois de cada atualização do cPanel
set -euo pipefail

RC=/usr/local/cpanel/base/3rdparty/roundcube
STORE=/opt/force_password_change
BACKUP=/var/lib/force_password_change   # estado original, usado pelo uninstall.sh
PLUGIN=force_password_change
MARK="# force_password_change"
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"

die() { echo "Erro: $*" >&2; exit 1; }
log() { echo "[force_password_change] $*"; }

[ "$(id -u)" -eq 0 ] || die "Rode como root"
[ -d "$RC/plugins" ] || die "Roundcube do cPanel não encontrado em $RC"
[ -f "$SRC_DIR/$PLUGIN/$PLUGIN.php" ] || die "Rode o script de dentro da pasta do projeto"

PHP=php
[ -x /usr/local/cpanel/3rdparty/bin/php ] && PHP=/usr/local/cpanel/3rdparty/bin/php

# Guarda uma cópia em /opt (usada para reaplicar depois do upcp)
if [ "$SRC_DIR" != "$STORE" ]; then
    mkdir -p "$STORE"
    cp -a "$SRC_DIR/." "$STORE/"
    rm -rf "$STORE/test"   # ambiente de teste local, não vai pro servidor
fi
chmod 755 "$STORE/install.sh" "$STORE/uninstall.sh" "$STORE/force-pw" "$STORE/force-pw-batch"

# guarda a config original do Roundcube (só na primeira vez), para o uninstall.sh
mkdir -p "$BACKUP"
[ -f "$BACKUP/config.inc.php.orig" ] || cp -a "$RC/config/config.inc.php" "$BACKUP/config.inc.php.orig"
ln -sf "$STORE/force-pw" /usr/local/sbin/force-pw
ln -sf "$STORE/force-pw-batch" /usr/local/sbin/force-pw-batch

# Copia o plugin para o Roundcube
rm -rf "${RC:?}/plugins/$PLUGIN"
cp -a "$STORE/$PLUGIN" "$RC/plugins/$PLUGIN"
chown -R root:root "$RC/plugins/$PLUGIN"
find "$RC/plugins/$PLUGIN" -type d -exec chmod 755 {} +
find "$RC/plugins/$PLUGIN" -type f -exec chmod 644 {} +
log "Plugin copiado para $RC/plugins/$PLUGIN"

#  Plugin "password" com o driver do cPanel
#    O Roundcube do cPanel não traz esse plugin completo, então baixamos o
#    oficial da mesma versão do Roundcube instalado (guardado em cache em /opt)
#    Se a versão do Roundcube mudar (ex.: atualização do cPanel), baixa de novo
PWCONF="$RC/plugins/password/config.inc.php"
PWMARK="$RC/plugins/password/.instalado_por_force_password_change"   # contém a versão instalada
VER=$(grep -oP "define\(\s*'RCMAIL_VERSION'\s*,\s*'\K[0-9.]+" "$RC/program/include/iniset.php" | head -1 || true)
[ -n "$VER" ] || die "Não foi possível detectar a versão do Roundcube em $RC/program/include/iniset.php"
log "Roundcube instalado: versão $VER"

NEED_PW=0
if [ ! -f "$RC/plugins/password/password.php" ] || [ ! -f "$RC/plugins/password/drivers/cpanel.php" ]; then
    NEED_PW=1
elif [ -f "$PWMARK" ] && [ "$(cat "$PWMARK")" != "$VER" ]; then
    log "Plugin password está na versão $(cat "$PWMARK"), o Roundcube agora é $VER: atualizando"
    NEED_PW=1
fi

if [ "$NEED_PW" -eq 1 ]; then
    CACHE="$STORE/vendor/password-$VER"

    if [ ! -f "$CACHE/drivers/cpanel.php" ]; then
        log "Baixando o plugin password do Roundcube $VER"
        TMP=$(mktemp -d)
        trap 'rm -rf "$TMP"' EXIT
        URL="https://github.com/roundcube/roundcubemail/releases/download/$VER/roundcubemail-$VER.tar.gz"
        curl -fsSL -o "$TMP/rc.tar.gz" "$URL"         || die "Falha ao baixar o Roundcube $VER do GitHub"
        curl -fsSL -o "$TMP/rc.tar.gz.asc" "$URL.asc" || die "Falha ao baixar a assinatura do Roundcube $VER"

        # Confere a assinatura PGP com a chave oficial do Roundcube que vem no projeto
        # (Roundcube Developers, F3E4 C04B B3DB 5D42 15C4 5F7F 5AB2 BAA1 41C4 F7D5).
        command -v gpg >/dev/null || die "Comando gpg não encontrado (instale o pacote gnupg2)"
        [ -f "$STORE/roundcube-pubkey.asc" ] || die "Chave pública $STORE/roundcube-pubkey.asc não encontrada"
        mkdir -m 700 "$TMP/gnupg"
        GNUPGHOME="$TMP/gnupg" gpg --batch --quiet --dearmor -o "$TMP/roundcube.gpg" "$STORE/roundcube-pubkey.asc" \
            || die "Não foi possível ler a chave pública do Roundcube"
        if   command -v gpgv  >/dev/null; then VERIFY=(gpgv  --keyring "$TMP/roundcube.gpg")
        elif command -v gpgv2 >/dev/null; then VERIFY=(gpgv2 --keyring "$TMP/roundcube.gpg")
        else VERIFY=(env GNUPGHOME="$TMP/gnupg" gpg --batch --no-default-keyring --keyring "$TMP/roundcube.gpg" --verify)
        fi
        "${VERIFY[@]}" "$TMP/rc.tar.gz.asc" "$TMP/rc.tar.gz" 2>/dev/null \
            || die "ASSINATURA INVÁLIDA no pacote do Roundcube $VER, instalação cancelada"
        log "Assinatura PGP do pacote conferida"

        tar -xzf "$TMP/rc.tar.gz" -C "$TMP" "roundcubemail-$VER/plugins/password" \
            || die "Plugin password não encontrado no pacote do Roundcube $VER"
        [ -f "$TMP/roundcubemail-$VER/plugins/password/drivers/cpanel.php" ] \
            || die "O Roundcube $VER não tem o driver cpanel"
        rm -rf "$STORE"/vendor/password-*   # descarta versões antigas do cache
        mkdir -p "$STORE/vendor"
        cp -a "$TMP/roundcubemail-$VER/plugins/password" "$CACHE"
    fi

    # guarda o estado original do plugin password (só na primeira vez), para o uninstall.sh
    if [ ! -f "$BACKUP/password.state" ]; then
        mkdir -p "$BACKUP"
        if [ -d "$RC/plugins/password" ]; then
            rm -rf "$BACKUP/password-orig"
            cp -a "$RC/plugins/password" "$BACKUP/password-orig"
            echo present > "$BACKUP/password.state"
        else
            echo absent > "$BACKUP/password.state"
        fi
    fi

    # preserva config existente, se houver
    SAVED_CONF=""
    if [ -f "$PWCONF" ]; then SAVED_CONF=$(mktemp); cp -a "$PWCONF" "$SAVED_CONF"; fi
    rm -rf "${RC:?}/plugins/password"
    cp -a "$CACHE" "$RC/plugins/password"
    [ -n "$SAVED_CONF" ] && mv "$SAVED_CONF" "$PWCONF"
    echo "$VER" > "$PWMARK"
    chown -R root:root "$RC/plugins/password"
    find "$RC/plugins/password" -type d -exec chmod 755 {} +
    find "$RC/plugins/password" -type f -exec chmod 644 {} +
    log "Plugin password $VER instalado"
fi

# (re)escreve a config se ela não existe ou se foi criada por nós
if [ ! -f "$PWCONF" ] || grep -q "Criado por force_password_change" "$PWCONF"; then
    cat > "$PWCONF" <<'EOF'
<?php
// Criado por force_password_change/install.sh
$config['password_driver'] = 'cpanel';
// API do cPanel sempre no próprio servidor (não depende do host da sessão IMAP)
$config['password_cpanel_host'] = 'localhost';
$config['password_cpanel_port'] = 2096;
// A conexão é com o próprio servidor (localhost), e o certificado do cPanel não inclui o nome localhost
// A partir do Roundcube 1.7 o driver valida o certificado e a troca falha com "cURL error 51"
// O driver do 1.6 já não validava; no 1.6 esta opção é ignorada
$config['password_http_client'] = ['verify' => false];
$config['password_confirm_current'] = true;
$config['password_minimum_length'] = 12;
$config['password_require_nonalpha'] = true;
EOF
    chmod 644 "$PWCONF"
    log "Criado $PWCONF (driver cpanel)"
elif ! grep -Eq "password_driver'\]\s*=\s*['\"]cpanel['\"]" "$PWCONF"; then
    log "AVISO: $PWCONF já existe e não usa o driver cpanel, confira manualmente"
fi

# Ativa o plugin na config principal do Roundcube
CONF="$RC/config/config.inc.php"
[ -f "$CONF" ] || die "Config não encontrada: $CONF"
if ! grep -q "$MARK" "$CONF"; then
    cp -a "$CONF" "$CONF.bak-$(date +%Y%m%d%H%M%S)"
    perl -0pi -e 's/\?>\s*\z/\n/' "$CONF"   # remove "?>" final, se houver
    cat >> "$CONF" <<EOF

$MARK (gerenciado por $STORE/install.sh)
\$config['plugins'] = array_values(array_unique(array_merge(
    isset(\$config['plugins']) ? (array) \$config['plugins'] : [],
    ['password', '$PLUGIN']
)));
EOF
    if ! "$PHP" -l "$CONF" >/dev/null; then
        latest=$(ls -t "$CONF".bak-* | head -1)
        cp -a "$latest" "$CONF"
        die "Erro de sintaxe ao editar $CONF; backup restaurado"
    fi
    log "Plugin ativado em $CONF"
else
    log "Plugin já ativo em $CONF"
fi

# Hook pós-atualização do cPanel
HOOK=/scripts/postupcp
if [ ! -f "$HOOK" ]; then
    printf '#!/bin/bash\n' > "$HOOK"
fi
chmod 755 "$HOOK"
if ! grep -q "$MARK" "$HOOK"; then
    printf '\n%s\n[ -x %s/install.sh ] && %s/install.sh || true\n' "$MARK" "$STORE" "$STORE" >> "$HOOK"
    log "Hook adicionado em $HOOK"
fi

# Confere se o Roundcube consegue falar com a API do cPanel usada na troca de senha
code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 10 https://localhost:2096/execute/Email/passwd_pop 2>/dev/null || true)
if [ -z "$code" ] || [ "$code" = 000 ]; then
    log "AVISO: Sem resposta de https://localhost:2096, a troca de senha pelo Roundcube vai falhar, não marque contas antes de resolver"
else
    log "API do cPanel em localhost:2096 respondendo (HTTP $code)"
fi
if ! grep -q "password_http_client" "$PWCONF" 2>/dev/null; then
    log "AVISO: $PWCONF não tem password_http_client, no Roundcube 1.7 ou superior a troca de senha pode falhar com cURL error 51"
fi

log "Plugin force_password_change instalado, Use: force-pw add exemplo@dominio.com"
