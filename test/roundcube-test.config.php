<?php
// Somente para o teste local
$config['password_driver'] = 'dovecot_passwdfile';
$config['password_dovecot_passwdfile_path'] = '/srv/data/users';
$config['password_algorithm'] = 'clear';
$config['password_confirm_current'] = true;
$config['password_minimum_length'] = 12;
$config['password_require_nonalpha'] = true;
$config['force_password_change_path'] = '/srv/data/flags/%d/.force_pw_%l';
// "shadow" no formato do cPanel (caixa:hash:...), um arquivo por domínio
$config['force_password_change_shadow'] = '/srv/data/shadow/%d';
$config['login_rate_limit'] = 0; // só no teste: os testes fazem muitos logins seguidos
