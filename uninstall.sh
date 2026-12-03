#!/bin/bash
# Desfaz tudo o que o install.sh fez e deixa o Roundcube como estava no momenta da instalação do plugin.
#
#   sudo /opt/force_password_change/uninstall.sh
set -uo pipefail

RC=/usr/local/cpanel/base/3rdparty/roundcube
STORE=/opt/force_password_change
BACKUP=/var/lib/force_password_change
PLUGIN=force_password_change
MARK="# force_password_change"
CONF="$RC/config/config.inc.php"
PWDIR="$RC/plugins/password"

log() { echo "[uninstall] $*"; }
[ "$(id -u)" -eq 0 ] || { echo "Rode como root" >&2; exit 1; }

PHP=php
[ -x /usr/local/cpanel/3rdparty/bin/php ] && PHP=/usr/local/cpanel/3rdparty/bin/php

# Desativa o plugin na config do Roundcube (é isso que tira o efeito na hora)
if [ -f "$CONF" ] && grep -q "$MARK" "$CONF"; then
    cp -a "$CONF" "$CONF.antes-uninstall-$(date +%Y%m%d%H%M%S)"
    perl -0pi -e 's/\n*# force_password_change \(gerenciado[^\n]*\n.*?\)\)\);\n/\n/s' "$CONF"
    if grep -q "$MARK" "$CONF" || ! "$PHP" -l "$CONF" >/dev/null 2>&1; then
        if [ -f "$BACKUP/config.inc.php.orig" ]; then
            cp -a "$BACKUP/config.inc.php.orig" "$CONF"
            log "Config restaurada a partir da cópia original"
        else
            log "ERRO: Não foi possível limpar $CONF, remova o bloco '$MARK' manualmente"
        fi
    else
        log "Plugin desativado em $CONF"
    fi
else
    log "Plugin já não estava ativo na config"
fi

# Remove o plugin
rm -rf "${RC:?}/plugins/$PLUGIN" && log "Pasta do plugin removida"

# Plugin password: volta ao estado original
if [ -f "$BACKUP/password.state" ]; then
    case "$(cat "$BACKUP/password.state")" in
        absent)
            rm -rf "$PWDIR"
            log "Plugin password removido (não existia antes)"
            ;;
        present)
            rm -rf "$PWDIR"
            cp -a "$BACKUP/password-orig" "$PWDIR"
            log "Plugin password restaurado ao original"
            ;;
    esac
elif [ -f "$PWDIR/config.inc.php" ] && grep -q "Criado por force_password_change" "$PWDIR/config.inc.php"; then
    rm -f "$PWDIR/config.inc.php"
    log "Config do plugin password criada pelo instalador removida"
fi

# Remove o hook do /scripts/postupcp
HOOK=/scripts/postupcp
if [ -f "$HOOK" ] && grep -q "$MARK" "$HOOK"; then
    perl -0pi -e 's/\n*# force_password_change\n[^\n]*\n/\n/' "$HOOK"
    log "Hook removido de $HOOK"
fi

# Remove as flags das contas marcadas
n=0
for owner in $(awk -F': ' '$2 != "" && $2 != "nobody" { print $2 }' /etc/userdomains 2>/dev/null | sort -u); do
    home=$(getent passwd "$owner" | cut -d: -f6)
    [ -n "$home" ] && [ -d "$home/etc" ] || continue
    while IFS= read -r f; do rm -f "$f"; n=$((n+1)); done \
        < <(find "$home/etc" -mindepth 2 -maxdepth 2 -type f -name '.force_pw_*' 2>/dev/null)
done
log "Flags de conta removidas: $n"

# Remove os comandos force-pw e force-pw-batch e os arquivos do projeto
rm -f /usr/local/sbin/force-pw /usr/local/sbin/force-pw-batch
rm -rf "$BACKUP" "$STORE" /var/log/force_password_change
log "Arquivos em $STORE, $BACKUP e /var/log/force_password_change removidos"

log "Concluído, o Roundcube vai voltar como antes da instalação do plugin"
