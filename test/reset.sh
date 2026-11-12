#!/bin/bash
# Recria os dados de teste: duas contas, só "marcado" fica marcada.
set -e
cd "$(dirname "$0")"
mkdir -p data && find data -mindepth 1 -delete  # não recria a pasta: ela está montada nos containers
mkdir -p data/mail data/flags/exemplo.com
printf 'marcado@exemplo.com:Senha123!::::::\nlivre@exemplo.com:Senha123!::::::\n' > data/users
mkdir -p data/shadow
printf 'marcado:$6$hashoriginal:20000::::::\nlivre:$6$hashlivre:20000::::::\n' > data/shadow/exemplo.com
echo '$6$hashoriginal' > data/flags/exemplo.com/.force_pw_marcado
chmod -R a+rwX data
echo "Contas: marcado@exemplo.com / livre@exemplo.com, senha: Senha123!"
