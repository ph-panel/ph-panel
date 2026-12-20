<?php
// PH-PANEL: spam filter settings of the mailbox inside Roundcube's settings [63]. The panel checks and applies everything; this plug-in only shows
// the form and passes the answers on over the local socket (the same call the SnappyMail plug-in uses).
require_once '/opt/phpanel/webmail/ph-redeem.php';

class ph_antispam extends rcube_plugin
{
    public $task = 'settings';
    private $rc;
    private $state = [];
    private $error = '';

    public function init()
    {
        $this->rc = rcmail::get_instance();
        $this->add_texts('localization/');
        $this->add_hook('settings_actions', [$this, 'settings_actions']);
        $this->register_action('plugin.ph_antispam', [$this, 'show']);
        $this->register_action('plugin.ph_antispam-save', [$this, 'save']);
    }

    public function settings_actions($args)
    {
        $args['actions'][] = [
            'action' => 'plugin.ph_antispam',
            'class' => 'ph-antispam',
            'label' => 'tab',
            'title' => 'tab',
            'domain' => 'ph_antispam',
        ];
        return $args;
    }

    private function client_ip(): string
    {
        $ip = $_SERVER['REMOTE_ADDR'] ?? '';
        return filter_var($ip, FILTER_VALIDATE_IP) ? $ip : '127.0.0.1';
    }

    private function ask(string $action, array $extra = []): array
    {
        $r = ph_call('/webmail/spam', array_merge([
            'secret' => ph_master_secret(),
            'email' => $this->rc->get_user_name(),
            'ip' => $this->client_ip(),
            'action' => $action,
        ], $extra));
        if (!$r) {
            return ['ok' => false, 'error' => $this->gettext('unreachable')];
        }
        $j = $r['json'] ?? $r;
        if (($r['code'] ?? 0) === 200 && !empty($j['ok'])) {
            return $j;
        }
        return ['ok' => false, 'error' => (is_string($j['error'] ?? null) && $j['error'] !== '') ? $j['error'] : $this->gettext('failed')];
    }

    public function show()
    {
        $this->state = $this->ask('get');
        $this->page();
    }

    private function page()
    {
        $this->register_handler('plugin.body', [$this, 'form']);
        $this->rc->output->set_pagetitle($this->gettext('tab'));
        $this->rc->output->send('plugin');
    }

    public function save()
    {
        $list = static fn($v) => array_values(array_filter(array_map('trim', preg_split('/\r?\n/', (string) $v)), 'strlen'));
        $in = static fn($k) => (string) rcube_utils::get_input_value($k, rcube_utils::INPUT_POST);
        $r = $this->ask('save', [
            'use_account' => $in('_use_account') === '1',
            'preset' => $in('_preset'),
            'greylist' => $in('_grey'),
            'allow' => $list(rcube_utils::get_input_value('_allow', rcube_utils::INPUT_POST, true)),
            'block' => $list(rcube_utils::get_input_value('_block', rcube_utils::INPUT_POST, true)),
        ]);
        if (!empty($r['ok'])) {
            $this->state = $r;
            $this->rc->output->command('display_message', $this->gettext('saved'), 'confirmation');
        } else {
            $this->state = $this->ask('get');
            $this->rc->output->command('display_message', $r['error'] ?? $this->gettext('failed'), 'error');
        }
        $this->rc->overwrite_action('plugin.ph_antispam');
        $this->page();
    }

    public function form()
    {
        $s = $this->state;
        $title = html::div(['id' => 'prefs-title', 'class' => 'boxtitle'], rcube::Q($this->gettext('tab')));
        if (empty($s['ok'])) {
            $msg = $s['error'] ?? $this->gettext('failed');
            return $title . html::div(['class' => 'box formcontainer scroller'], html::div(['class' => 'boxcontent formcontent'], html::p(null, rcube::Q($msg))));
        }
        if (empty($s['allowed'])) {
            return $title . html::div(['class' => 'box formcontainer scroller'], html::div(['class' => 'boxcontent formcontent'], html::p(null, rcube::Q($this->gettext('not_allowed')))));
        }
        $table = new html_table(['cols' => 2, 'class' => 'propform']);
        $follow = new html_checkbox(['name' => '_use_account', 'id' => 'ph-sp-follow', 'value' => '1']);
        $table->add('title', html::label('ph-sp-follow', rcube::Q($this->gettext('follow'))));
        $table->add(null, $follow->show(!empty($s['use_account']) ? '1' : ''));
        $preset = new html_select(['name' => '_preset', 'id' => 'ph-sp-preset']);
        foreach (['relaxed', 'balanced', 'strict'] as $k) {
            $preset->add($this->gettext($k), $k);
        }
        $choice = in_array($s['choice'] ?? '', ['relaxed', 'balanced', 'strict'], true) ? $s['choice'] : 'balanced';
        $table->add('title', html::label('ph-sp-preset', rcube::Q($this->gettext('preset'))));
        $table->add(null, $preset->show($choice));
        $grey = new html_select(['name' => '_grey', 'id' => 'ph-sp-grey']);
        $grey->add($this->gettext('grey_off'), 'off');
        $grey->add($this->gettext('grey_on'), 'on');
        $table->add('title', html::label('ph-sp-grey', rcube::Q($this->gettext('grey'))));
        $table->add(null, $grey->show(($s['greylist'] ?? 'off') === 'on' ? 'on' : 'off'));
        if (($s['lists'] ?? true) !== false) {
            $allow = new html_textarea(['name' => '_allow', 'id' => 'ph-sp-allow', 'rows' => 4, 'cols' => 40, 'spellcheck' => 'false']);
            $table->add('title', html::label('ph-sp-allow', rcube::Q($this->gettext('allow'))));
            $table->add(null, $allow->show((string) ($s['allow'] ?? '')));
            $block = new html_textarea(['name' => '_block', 'id' => 'ph-sp-block', 'rows' => 4, 'cols' => 40, 'spellcheck' => 'false']);
            $table->add('title', html::label('ph-sp-block', rcube::Q($this->gettext('block'))));
            $table->add(null, $block->show((string) ($s['block'] ?? '')));
        }
        $sum = '';
        foreach (array_slice($s['summary'] ?? [], 0, 3) as $l) {
            $sum .= html::tag('li', null, rcube::Q(($l['label'] ?? '') . ': ') . html::tag('b', null, rcube::Q($l['value'] ?? '')));
        }
        $button = $this->rc->output->button(['command' => 'plugin.ph_antispam-save', 'class' => 'button mainaction submit', 'label' => 'save']);
        $this->rc->output->add_gui_object('phspamform', 'ph-antispam-form');
        $this->include_script('ph_antispam.js');
        $form = $this->rc->output->form_tag(
            ['id' => 'ph-antispam-form', 'name' => 'ph-antispam-form', 'method' => 'post', 'action' => './?_task=settings&_action=plugin.ph_antispam-save'],
            html::p(null, rcube::Q($this->gettext('intro'))) . $table->show() . ($sum ? html::tag('ul', ['class' => 'hint proplist'], $sum) : '')
        );
        return $title . html::div(['class' => 'box formcontainer scroller'], html::div(['class' => 'boxcontent formcontent'], $form) . html::p(['class' => 'formbuttons footerleft'], $button));
    }
}
