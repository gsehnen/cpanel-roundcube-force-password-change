# 🔐 Troca de senha obrigatória no Roundcube (cPanel)

Plugin para o **Roundcube do cPanel** que obriga contas de e-mail **marcadas** a trocarem a senha no próximo login do webmail.

```
sudo force-pw add cliente@dominio.com
```

No próximo login, o cliente cai direto na tela de troca de senha e não consegue usar o e-mail até trocar. Depois da troca, a caixa de entrada abre normalmente e a conta não é mais cobrada.

---

## Sumário

- [Como funciona](#como-funciona)
- [O que é instalado no servidor](#o-que-é-instalado-no-servidor)
- [Requisitos](#requisitos)
- [Instalação](#instalação)
- [Uso](#uso)
- [Conta comprometida / senha vazada](#️-conta-comprometida--senha-vazada)
- [Atualizações do cPanel](#atualizações-do-cpanel)
- [Desinstalação](#desinstalação)
- [Segurança](#segurança)
- [Solução de problemas](#solução-de-problemas)
- [Testes locais](#testes-locais)
- [Estrutura do projeto](#estrutura-do-projeto)

---

## Como funciona

```
  Admin                        Cliente (webmail)
  ─────                        ─────────────────
  force-pw add cliente@...
        │
        ▼
  cria a marcação ────────────▶ faz login no Roundcube
  (guarda o hash da                    │
   senha atual)                        ▼
                               cai na tela "Trocar senha"
                               (qualquer outra tela volta pra cá)
                                       │
                                       ▼
                               troca a senha
                                       │
                                       ▼
                               marcação apagada ✔
                               caixa de entrada abre normalmente
                               próximos logins: entra direto
```

### A marcação

Cada conta marcada tem um arquivo na home do usuário cPanel dono do domínio:

```
/home/<usuario_cpanel>/etc/<dominio>/.force_pw_<caixa>
```

Dentro dele fica o **hash da senha** no momento da marcação, copiado do arquivo de senhas do cPanel (`.../etc/<dominio>/shadow`). É a senha criptografada, nunca a senha em si.

### Quando a conta é liberada

A marcação some sozinha quando a senha muda, **por qualquer caminho**:

| Onde a senha foi trocada | Como o plugin percebe |
|---|---|
| Na tela forçada do Roundcube | evento de troca de senha do Roundcube |
| Na tela **Senha e Segurança** do cPanel | o hash atual ficou diferente do guardado |
| Pelo admin, no WHM/cPanel | o hash atual ficou diferente do guardado |

A verificação acontece no login, a cada tela enquanto a conta está bloqueada, e também nos comandos `force-pw list` e `force-pw status`.

### O que fica bloqueado

Enquanto a troca está pendente, todas as telas do Roundcube (e-mail, escrever, contatos, configurações e as chamadas internas via AJAX) redirecionam para a troca de senha. Só ficam liberados a tela de senha, o **logout** e o keep-alive da sessão.

> ℹ️ O bloqueio vale **só para o webmail**. Outlook, celular e qualquer cliente IMAP/POP/SMTP continuam funcionando normalmente.

---

## O que é instalado no servidor

| Item | O que é |
|---|---|
| Plugin **`password`** | Plugin **oficial** do Roundcube que cria a tela de troca de senha. O cPanel não inclui esse plugin, então o instalador baixa a versão igual à do Roundcube do servidor, do GitHub oficial, com **assinatura PGP conferida**. Usa o driver `cpanel`, que troca a senha pela API do próprio cPanel (`localhost:2096`). |
| Plugin **`force_password_change`** | Este projeto: faz a cobrança da troca. |
| Comando **`force-pw`** | Marca e desmarca contas (`/usr/local/sbin/force-pw`). |
| Hook em `/scripts/postupcp` | Reinstala os plugins depois de cada atualização do cPanel. |

**Efeito colateral bom:** todos os usuários do webmail passam a ter a opção **Configurações → Senha** dentro do Roundcube. A troca exige a senha atual, no mínimo 12 caracteres e pelo menos um número e um símbolo, além das regras de força de senha do próprio cPanel.

---

## Requisitos

- Servidor **cPanel** com acesso **root**
- Roundcube **1.6.x** (o que vem com o cPanel)
- Acesso de saída ao **GitHub** durante a instalação (para baixar o plugin `password`)
- `gpg`, `curl` e `perl`, que já vêm em servidores cPanel
- ⚠️ **Sem `mod_ruid2` no Apache.** Veja [Erro 502 no webmail](#erro-502-no-webmail)

---

## Instalação

```bash
# no seu computador
scp -r cpanel-roundcube-force-password-change usuario@servidor:~/

# no servidor
cd ~/cpanel-roundcube-force-password-change
sudo ./install.sh
```

Saída esperada:

```
[force_password_change] plugin copiado para .../plugins/force_password_change
[force_password_change] Roundcube instalado: versão 1.6.x
[force_password_change] baixando o plugin password do Roundcube 1.6.x
[force_password_change] assinatura PGP do pacote conferida
[force_password_change] plugin password 1.6.x instalado
[force_password_change] criado .../plugins/password/config.inc.php (driver cpanel)
[force_password_change] plugin ativado em .../config/config.inc.php
[force_password_change] hook adicionado em /scripts/postupcp
[force_password_change] Plugin force_password_change instalado, Use: force-pw add exemplo@dominio.com
```

O instalador:
- pode ser rodado várias vezes; rodar de novo só atualiza;
- guarda uma cópia do projeto em `/opt/force_password_change`, então a pasta em `~` pode ser apagada depois;
- guarda o estado original do Roundcube em `/var/lib/force_password_change`, usado na desinstalação;
- faz backup da config do Roundcube (`config.inc.php.bak-*`) e confere a sintaxe depois de editar.

### Primeiro teste (com uma conta sua)

```bash
sudo force-pw add teste@seudominio.com
```

1. Entre no webmail com essa conta. Você deve cair na troca de senha.
2. Tente abrir os e-mails. Tem que voltar para a tela de senha.
3. Troque a senha. A caixa de entrada abre sozinha em seguida.
4. Clique em **Sair** e entre de novo. Deve entrar direto.
5. `sudo force-pw status teste@seudominio.com` deve mostrar **NÃO MARCADA**.

---

## Uso

```bash
sudo force-pw add    cliente@dominio.com   # marca: troca obrigatória no próximo login
sudo force-pw remove cliente@dominio.com   # desmarca
sudo force-pw status cliente@dominio.com   # mostra se está marcada
sudo force-pw list                         # lista todas as contas marcadas
```

### Marcar ou desmarcar várias contas de uma vez

Crie um arquivo com um e-mail por linha e use o `force-pw-batch`:

```bash
sudo force-pw-batch contas.txt --dry-run            # só confere as contas e mostra quantas estão marcadas
sudo force-pw-batch contas.txt                      # confere, pede confirmação e marca, 1s entre cada conta
sudo force-pw-batch contas.txt --remove --dry-run   # mostra quantas seriam desmarcadas
sudo force-pw-batch contas.txt --remove             # desmarca as contas da lista
SLEEP=0.5 sudo -E force-pw-batch contas.txt         # muda o intervalo
```

- Antes de alterar, confere todas as contas; as que não existem são listadas e puladas
- No `--remove`, só as contas marcadas são desmarcadas; contas marcadas que não estão na lista não são tocadas
- Linhas vazias, comentários (`#`) e repetidas são ignoradas; aceita arquivo com CRLF (Windows)
- Se a linha tiver `;` ou `,`, vale só a primeira coluna, mas prefira mandar pro servidor só os e-mails, sem senhas
- O resultado de cada conta fica em `/var/log/force_password_change/batch-<data>.log`

---

## ⚠️ Conta comprometida / senha vazada

**Não basta marcar a conta.** Quem estiver com a senha vazada também pode entrar no webmail. Se ele entrar primeiro, é ele que escolhe a senha nova e **toma a conta**.

Procedimento correto:

1. **Troque a senha** da conta no WHM/cPanel. Isso derruba o invasor.
2. Passe essa senha temporária para o cliente.
3. Marque a conta: `sudo force-pw add cliente@dominio.com`
4. No primeiro acesso, o cliente escolhe a senha dele.

---

## Atualizações do cPanel

Uma atualização do cPanel pode sobrescrever o Roundcube. O hook em `/scripts/postupcp` roda o instalador logo depois e:

- reativa o plugin na config, se ela tiver sido sobrescrita;
- **baixa o plugin `password` de novo se a versão do Roundcube mudou**, sempre conferindo a assinatura;
- termina com `|| true`, então **uma falha nunca interrompe a atualização do cPanel**.

**Se a reinstalação falhar** (ex.: GitHub fora do ar) e o plugin `password` tiver sumido, o `force_password_change` **se desliga sozinho**: todos usam o e-mail normalmente, só a troca obrigatória fica desativada. O log registra:

```
force_password_change: plugin password indisponível, troca obrigatória DESATIVADA
```

Para reinstalar manualmente: `sudo /opt/force_password_change/install.sh`

---

## Desinstalação

```bash
sudo /opt/force_password_change/uninstall.sh
```

Deixa o Roundcube **exatamente como estava antes**:

1. tira o plugin da config (o efeito some na hora);
2. apaga o plugin `force_password_change`;
3. volta o plugin `password` ao estado original, ou o remove se ele não existia;
4. tira a linha do `/scripts/postupcp`;
5. apaga todas as marcações de contas;
6. remove o `force-pw`, `/opt/force_password_change` e `/var/lib/force_password_change`.

Não são desfeitos: as senhas que os clientes já trocaram (elas ficam no cPanel) e os backups `config.inc.php.bak-*` / `.antes-uninstall-*`, que são inofensivos e podem ser apagados.

---

## Segurança

- **Plugin `password`:** oficial, exige a senha atual para trocar e tem proteção CSRF. A chamada à API do cPanel fica no próprio servidor (`localhost`).
- **Integridade do download:** o pacote do Roundcube é verificado com a chave PGP oficial ([`roundcube-pubkey.asc`](roundcube-pubkey.asc), impressão digital `F3E4 C04B B3DB 5D42 15C4 5F7F 5AB2 BAA1 41C4 F7D5`). Se a assinatura não bater, a instalação é cancelada.
- **`force_password_change`:** não recebe nenhum dado digitado pelo usuário. O caminho da marcação é montado a partir do login, que é validado antes. Roda com as permissões do usuário cPanel, como o resto do webmail.
- **Na dúvida, continua cobrando:** se o hash atual não puder ser lido, a conta continua bloqueada até trocar a senha.
- **Limitação:** o dono da conta cPanel pode apagar as marcações das caixas dele pelo Gerenciador de Arquivos. Isso só contorna a regra dentro da própria conta.

---

## Solução de problemas

### Erro 502 no webmail

**Sintoma:** depois de trocar a senha (por qualquer caminho, até pela tela nativa do cPanel), clicar em **Sair** pelo subdomínio `webmail.` dá **HTTP 502**. Pela porta direta (`:2096`) funciona.

**Causa:** módulo **`mod_ruid2`** no Apache. O proxy do subdomínio passa a falar com o cPanel como o usuário do site, e o cPanel não confia nele. O log do cPanel mostra:

```
proxy trust miss: ... is not a verified trusted proxy (peer_uid=1001: not a trusted proxy UID)
```

**Não é causado por este plugin.** Para conferir:

```bash
httpd -M 2>/dev/null | grep -i ruid
```

**Correção:** WHM → **EasyApache 4** → *Save as profile* (backup) → *Customize* → *Apache Modules* → desmarcar **mod_ruid2** → *Review* → *Provision*. Antes, confirme no **MultiPHP Manager** que os sites usam **PHP-FPM**.

Para liberar uma sessão que ficou travada com 502:

```bash
sudo ls /var/cpanel/sessions/raw/ | grep 'conta@dominio'
sudo find /var/cpanel/sessions -name 'conta@dominio:XXXX*' -delete
```

Depois, limpe os cookies do site no navegador.

### Troca de senha pelo Roundcube falha com "cURL error 51"

**Sintoma:** ninguém consegue salvar a senha nova no Roundcube, e o `errors.log` do usuário cPanel mostra:

```
Password plugin: Failed to post to https://localhost:2096/execute/Email/passwd_pop: cURL error 51: SSL: no alternative certificate subject name matches target host name 'localhost'
```

**Causa:** a partir do Roundcube 1.7 o driver `cpanel` valida o certificado, e o certificado do cPanel não inclui o nome `localhost`. No 1.6 o driver não validava, por isso funcionava antes da atualização.

**Correção:** o `install.sh` grava `$config['password_http_client'] = ['verify' => false];` na config do plugin password. A conexão é só com o próprio servidor, então não sai para a rede. Se a config foi criada por uma versão antiga do instalador, rode o `install.sh` de novo. Para conferir:

```bash
grep password_http_client /usr/local/cpanel/base/3rdparty/roundcube/plugins/password/config.inc.php
grep -h "cURL error" /home/*/logs/roundcube/errors.log | tail
```

### "Authentication failed" no Roundcube depois de trocar a senha pelo cPanel

É normal: o Roundcube que estava aberto guardou a senha antiga. Saia e entre de novo com a senha nova.

### `force-pw add` avisa "O hash da senha ... não foi encontrado"

```
Aviso: O hash da senha em .../etc/<dominio>/shadow não foi encontrado, a conta só será liberada trocando a senha pelo Roundcube
```

O arquivo `.../etc/<dominio>/shadow` não tem a caixa ou está num formato diferente. A marcação funciona, mas a conta só é liberada com a troca pelo Roundcube.

### A troca de senha no Roundcube dá erro

```bash
sudo grep -v Deprecated /home/<usuario_cpanel>/logs/roundcube/errors.log | tail -20
sudo tail -20 /etc/apache2/logs/error_log
```

### Onde ficam os logs

| Log | Caminho |
|---|---|
| Roundcube (por usuário cPanel) | `/home/<usuario>/logs/roundcube/errors.log` |
| cPanel | `/usr/local/cpanel/logs/error_log` |
| Apache (proxy do webmail) | `/etc/apache2/logs/error_log` |
| Última atualização do cPanel | `/var/cpanel/updatelogs/last` |

---

## Testes locais

A pasta [`test/`](test/) sobe um ambiente com **Docker**: Roundcube 1.6 oficial e Dovecot (IMAP). Nele dá para testar o plugin sem tocar no servidor.

```bash
cd test
./reset.sh                 # cria as contas de teste
docker compose up -d       # sobe em http://localhost:8088
./run-tests.sh             # roda os testes automáticos
docker compose down        # desliga
```

Contas: `marcado@exemplo.com` (marcada) e `livre@exemplo.com`, senha `Senha123!`.

Os testes cobrem:
- conta não marcada entra normalmente;
- conta marcada cai na troca de senha e não consegue sair dela (inclusive via AJAX);
- senha atual errada mantém o bloqueio;
- troca correta libera e apaga a marcação;
- novo login entra direto;
- troca de senha por fora (cPanel/WHM), antes do login e durante a sessão bloqueada;
- hash igual continua cobrando.

> No ambiente local a troca de senha usa o driver `dovecot_passwdfile`. No cPanel é o driver `cpanel`. Por isso, depois de instalar no servidor, sempre teste com uma conta real.

---

## Estrutura do projeto

```
.
├── install.sh                     # instala / reaplica (também chamado pelo postupcp)
├── uninstall.sh                   # desfaz tudo
├── force-pw                       # comando para marcar/desmarcar contas
├── force-pw-batch                 # marca ou desmarca contas em lote a partir de um arquivo
├── roundcube-pubkey.asc           # chave PGP oficial do Roundcube
├── force_password_change/         # o plugin
│   ├── force_password_change.php
│   ├── config.inc.php.dist        # opções (caminhos da marcação e do shadow)
│   └── localization/              # mensagens (pt_BR, en_US)
└── test/                          # ambiente Docker de testes
```
