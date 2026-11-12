<?php

/**
 * force_password_change
 *
 * Obriga contas de e-mail marcadas a trocarem a senha no próximo login do
 * Roundcube (cPanel). Uma conta está marcada quando existe o arquivo de flag,
 * por padrão:  <home do usuário cPanel>/etc/<dominio>/.force_pw_<caixa>
 *
 * Enquanto a troca não é feita, todas as telas redirecionam para a página de
 * troca de senha (plugin "password"). A flag é removida quando a senha muda
 * pelo Roundcube, pela tela do cPanel ou pelo WHM (o arquivo de flag guarda o
 * hash da senha no momento da marcação).
 */
class force_password_change extends rcube_plugin
{
    const SESS_KEY = 'force_password_change';

    /** Ações liberadas mesmo com a troca pendente (em qualquer task) */
    private static $always_allowed_actions = ['keep-alive', 'refresh'];

    /** Ações liberadas na task "settings" */
    private static $settings_allowed_actions = ['plugin.password', 'plugin.password-save'];

    /** @var rcmail */
    private $rc;

    public function init()
    {
        $this->rc = rcmail::get_instance();

        $this->load_config();

        // Sem o plugin password não há tela de troca: o plugin fica inativo em vez de
        // prender usuários marcados numa página que não existe (ex.: atualização do
        // cPanel apagou o plugin password e a reinstalação falhou).
        if (!$this->require_plugin('password')) {
            rcube::raise_error([
                'code'    => 500,
                'file'    => __FILE__,
                'line'    => __LINE__,
                'message' => 'force_password_change: plugin password indisponível, troca obrigatória DESATIVADA',
            ], true, false);
            return;
        }

        $this->add_texts('localization/');

        $this->add_hook('login_after', [$this, 'login_after']);
        $this->add_hook('startup', [$this, 'startup']);
        $this->add_hook('password_change', [$this, 'password_change']);
    }

    /**
     * Logo após o login: se a conta estiver marcada, ativa a troca obrigatória
     * e manda direto para a tela de senha.
     */
    public function login_after($args)
    {
        if ($this->change_required()) {
            $_SESSION[self::SESS_KEY] = true;

            $args['_task']   = 'settings';
            $args['_action'] = 'plugin.password';
        }

        return $args;
    }

    /**
     * Em toda requisição: enquanto a troca estiver pendente, bloqueia tudo que
     * não seja a tela de senha, o logout ou o keep-alive da sessão.
     */
    public function startup($args)
    {
        if (empty($_SESSION[self::SESS_KEY]) || empty($_SESSION['user_id'])) {
            return $args;
        }

        // A senha pode ter sido trocada por fora (tela do cPanel, WHM) ou a conta desmarcada
        if (!$this->change_required()) {
            $this->rc->session->remove(self::SESS_KEY);
            return $args;
        }

        $task   = (string) $args['task'];
        $action = (string) $args['action'];

        if (in_array($task, ['login', 'logout'], true)
            || in_array($action, self::$always_allowed_actions, true)
        ) {
            return $args;
        }

        if ($task === 'settings' && in_array($action, self::$settings_allowed_actions, true)) {
            if ($action === 'plugin.password') {
                $this->rc->output->show_message('force_password_change.mustchange', 'warning');
            }

            return $args;
        }

        // Qualquer outra tela volta para a troca de senha (funciona para HTML e AJAX)
        $this->rc->output->redirect(['_task' => 'settings', '_action' => 'plugin.password']);

        return $args; // não alcançado: redirect() encerra a requisição
    }

    /**
     * Disparado pelo plugin "password" depois de uma troca bem-sucedida.
     * Não pode encerrar a requisição aqui, o plugin password ainda precisa
     * atualizar a senha guardada na sessão depois deste hook.
     */
    public function password_change($args)
    {
        $file = $this->flag_file();

        if ($file && file_exists($file) && !@unlink($file)) {
            rcube::raise_error([
                'code'    => 500,
                'file'    => __FILE__,
                'line'    => __LINE__,
                'message' => "force_password_change: não foi possível remover $file",
            ], true, false);
        }

        if (!empty($_SESSION[self::SESS_KEY])) {
            $this->rc->session->remove(self::SESS_KEY);

            // Depois de mostrar a mensagem de sucesso, leva o usuário para a caixa de entrada
            if (method_exists($this->rc->output, 'add_script')) {
                $url = $this->rc->url(['_task' => 'mail']);
                $this->rc->output->add_script(
                    sprintf('window.setTimeout(function() { window.top.location.href = %s; }, 2500);', json_encode($url)),
                    'docready'
                );
            }
        }

        return $args;
    }

    /**
     * A conta ainda precisa trocar a senha?
     *
     * O force-pw grava no arquivo de flag o hash da senha no momento da marcação.
     * Se o hash atual for diferente, a senha já foi trocada (por qualquer meio)
     * a flag é removida e a conta é liberada.
     */
    private function change_required()
    {
        $file = $this->flag_file();

        if (!$file || !file_exists($file)) {
            return false;
        }

        $stored = trim((string) @file_get_contents($file));
        if ($stored === '') {
            return true; // flag sem hash: só sai trocando pelo Roundcube
        }

        $current = $this->current_hash();
        if ($current === null) {
            return true; // não deu pra ler o hash atual: por segurança, continua cobrando
        }

        if (!hash_equals($stored, $current)) {
            @unlink($file);
            return false;
        }

        return true;
    }

    /**
     * Hash atual da senha da caixa, lido do shadow do domínio no cPanel
     * (<home>/etc/<dominio>/shadow, linhas "caixa:hash:...").
     */
    private function current_hash()
    {
        if (!($acc = $this->account())) {
            return null;
        }

        $template = $this->rc->config->get('force_password_change_shadow', '%h/etc/%d/shadow');
        $shadow   = $this->expand($template, $acc);
        $lines    = @file($shadow, FILE_IGNORE_NEW_LINES);

        if ($lines === false) {
            return null;
        }

        foreach ($lines as $line) {
            $parts = explode(':', $line);
            if (count($parts) >= 2 && strtolower($parts[0]) === $acc['local']) {
                return $parts[1];
            }
        }

        return null;
    }

    /**
     * Caminho do arquivo de flag do usuário logado, ou null se não der para
     * determinar (ex.: login com a conta principal do cPanel, sem @).
     */
    private function flag_file()
    {
        if (!($acc = $this->account())) {
            return null;
        }

        $template = $this->rc->config->get('force_password_change_path', '%h/etc/%d/.force_pw_%l');

        return $this->expand($template, $acc);
    }

    /**
     * Home, domínio e caixa do usuário logado (validados), ou null.
     */
    private function account()
    {
        $username = (string) $this->rc->get_user_name();

        if (!preg_match('/^([A-Za-z0-9._%+=&\-]+)@([A-Za-z0-9.\-]+)$/', $username, $m)) {
            return null;
        }

        $local  = strtolower($m[1]);
        $domain = strtolower($m[2]);

        if (strpos($domain, '..') !== false) {
            return null;
        }

        $home = $this->home_dir();
        if (!$home) {
            return null;
        }

        return ['home' => $home, 'domain' => $domain, 'local' => $local];
    }

    private function expand($template, array $acc)
    {
        return strtr($template, ['%h' => $acc['home'], '%d' => $acc['domain'], '%l' => $acc['local']]);
    }

    /**
     * No cPanel o webmail roda como o usuário dono da conta, então a home do
     * processo é a home do usuário cPanel.
     */
    private function home_dir()
    {
        if (function_exists('posix_getpwuid') && function_exists('posix_geteuid')) {
            $pw = posix_getpwuid(posix_geteuid());
            if (!empty($pw['dir'])) {
                return rtrim($pw['dir'], '/');
            }
        }

        $home = getenv('HOME');

        return $home ? rtrim($home, '/') : null;
    }
}
