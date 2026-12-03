#!/bin/bash
# Testes automáticos do plugin contra o ambiente docker (rode ./reset.sh antes).
set -u
BASE=${BASE:-http://localhost:8088}
PASS=0; FAIL=0
ok()   { echo "  OK   $*"; PASS=$((PASS+1)); }
fail() { echo "  FALHA $*"; FAIL=$((FAIL+1)); }

JAR=""
new_session() { JAR=$(mktemp); }
# GET, retorna o header Location (vazio se não houver redirect)
loc()  { curl -s -o /dev/null -b "$JAR" -c "$JAR" -w '%{redirect_url}' "$BASE/$1"; }
body() { curl -s -b "$JAR" -c "$JAR" "$BASE/$1"; }
token_from_login() { body '?_task=login' | grep -oP 'name="_token" value="\K[^"]+'; }
token_from_page()  { body "$1" | grep -oP '"request_token":"\K[^"]+'; }

login() { # user pass -> imprime Location
    local t; t=$(token_from_login)
    curl -s -o /dev/null -b "$JAR" -c "$JAR" -w '%{redirect_url}' \
        --data-urlencode "_token=$t" -d '_task=login&_action=login&_timezone=America/Sao_Paulo' \
        --data-urlencode "_user=$1" --data-urlencode "_pass=$2" "$BASE/?_task=login"
}
change_pw() { # cur new -> imprime corpo
    local t; t=$(token_from_page '?_task=settings&_action=plugin.password')
    curl -s -b "$JAR" -c "$JAR" --data-urlencode "_token=$t" \
        -d '_task=settings&_action=plugin.password-save' \
        --data-urlencode "_curpasswd=$1" --data-urlencode "_newpasswd=$2" --data-urlencode "_confpasswd=$2" \
        "$BASE/?_task=settings&_action=plugin.password-save"
}

FLAG=data/flags/exemplo.com/.force_pw_marcado

echo "1) Conta NÃO marcada entra normalmente"
new_session
l=$(login livre@exemplo.com 'Senha123!')
[[ "$l" == *"_task=mail"* ]] && ok "login vai para o mail ($l)" || fail "login foi para: $l"
b=$(body '?_task=mail&_mbox=INBOX')
grep -q '"mailbox":"INBOX"' <<<"$b" && ! grep -q 'name="_user"' <<<"$b" && ok "abre a caixa de entrada" || fail "caixa de entrada não carregou"

echo "2) Conta marcada cai na troca de senha"
new_session
l=$(login marcado@exemplo.com 'Senha123!')
[[ "$l" == *"_action=plugin.password"* ]] && ok "login redireciona para troca ($l)" || fail "login foi para: $l"
b=$(body '?_task=settings&_action=plugin.password')
grep -q 'trocar sua senha antes de continuar\|must change your password' <<<"$b" && ok "mostra aviso" || fail "aviso não apareceu"
grep -q '_newpasswd' <<<"$b" && ok "formulário de senha aparece" || fail "formulário não apareceu"

echo "3) Conta marcada não consegue sair da tela de senha"
for u in '?_task=mail' '?_task=mail&_mbox=INBOX' '?_task=addressbook' '?_task=settings' '?_task=settings&_action=preferences' '?_task=mail&_action=compose'; do
    l=$(loc "$u")
    [[ "$l" == *"_action=plugin.password"* ]] && ok "$u bloqueado" || fail "$u não bloqueado (redirect: '$l')"
done
r=$(curl -s -b "$JAR" -c "$JAR" -H 'X-Roundcube-Request: x' "$BASE/?_task=mail&_action=list&_remote=1&_mbox=INBOX")
grep -q 'plugin.password' <<<"$r" && ok "requisição AJAX também é redirecionada" || fail "AJAX passou: ${r:0:150}"

echo "4) Troca com senha atual errada falha e mantém o bloqueio"
change_pw 'errada' 'NovaSenha#2026' >/dev/null
[ -e "$FLAG" ] && ok "flag continua lá" || fail "flag sumiu"
l=$(loc '?_task=mail'); [[ "$l" == *"plugin.password"* ]] && ok "continua bloqueado" || fail "desbloqueou: '$l'"

echo "5) Troca correta libera"
b=$(change_pw 'Senha123!' 'NovaSenha#2026')
grep -q 'window.top.location.href' <<<"$b" && ok "página agenda ida para a caixa de entrada" || fail "sem redirect pós-troca"
[ ! -e "$FLAG" ] && ok "flag removida" || fail "flag ainda existe"
grep -q '^marcado@exemplo.com:NovaSenha#2026:' data/users && ok "senha mudou no backend" || fail "senha não mudou no backend"
sleep 2  # o Dovecot só relê o arquivo de senhas quando o mtime (em segundos) muda
b=$(body '?_task=mail&_mbox=INBOX')
if grep -q '"task":"mail"' <<<"$b" && grep -q '"mailbox":"INBOX"' <<<"$b" && ! grep -q 'name="_user"' <<<"$b"; then
    ok "caixa de entrada liberada e carregada"
else
    fail "caixa de entrada não carregou"
fi

echo "6) Novo login com a senha nova entra direto"
new_session
l=$(login marcado@exemplo.com 'NovaSenha#2026')
[[ "$l" == *"_task=mail"* ]] && ok "login vai para o mail" || fail "login foi para: $l"

echo "7) Senha trocada por fora (cPanel/WHM) antes do login: entra direto e a flag some"
echo '$6$hashoriginal' > "$FLAG"
sed -i 's/^marcado:[^:]*:/marcado:$6$hashtrocadonocpanel:/' data/shadow/exemplo.com
new_session
l=$(login marcado@exemplo.com 'NovaSenha#2026')
[[ "$l" == *"_task=mail"* ]] && ok "login vai direto para o mail" || fail "login foi para: $l"
[ ! -e "$FLAG" ] && ok "flag removida" || fail "flag ainda existe"

echo "8) Senha trocada por fora DURANTE a sessão bloqueada: libera na próxima tela"
sed -i 's/^marcado:[^:]*:/marcado:$6$hashB:/' data/shadow/exemplo.com
echo '$6$hashB' > "$FLAG"
new_session
l=$(login marcado@exemplo.com 'NovaSenha#2026')
[[ "$l" == *"_action=plugin.password"* ]] && ok "marcada de novo: cai na troca" || fail "login foi para: $l"
l=$(loc '?_task=mail'); [[ "$l" == *"plugin.password"* ]] && ok "bloqueado" || fail "não bloqueou: '$l'"
sed -i 's/^marcado:[^:]*:/marcado:$6$hashC:/' data/shadow/exemplo.com
b=$(body '?_task=mail&_mbox=INBOX')
grep -q '"mailbox":"INBOX"' <<<"$b" && ok "liberado depois da troca por fora" || fail "continuou bloqueado"
[ ! -e "$FLAG" ] && ok "flag removida" || fail "flag ainda existe"

echo "9) Flag com hash igual ao atual continua cobrando (não libera à toa)"
echo '$6$hashC' > "$FLAG"
new_session
l=$(login marcado@exemplo.com 'NovaSenha#2026')
[[ "$l" == *"_action=plugin.password"* ]] && ok "cobra a troca" || fail "login foi para: $l"
[ -e "$FLAG" ] && ok "flag mantida" || fail "flag sumiu"

echo; echo "Resultado: $PASS ok, $FAIL falhas"
[ "$FAIL" -eq 0 ]
