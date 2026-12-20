<?php
// PH-PANEL: spam filter settings of the mailbox inside SnappyMail's settings [63].
require_once '/opt/phpanel/webmail/ph-redeem.php';

class PhAntispamPlugin extends \RainLoop\Plugins\AbstractPlugin
{
    const NAME = 'PH-PANEL spam filter';
    // SnappyMail caches the compiled template and script under the version: raise it whenever a file of the plug-in changes
    const VERSION = '1.1';
    const DESCRIPTION = 'Shows and changes the spam filter settings of the mailbox; the panel checks and applies them.';

    public function Init(): void
    {
        $this->UseLangs(true);
        $this->addJs('js/ph-antispam.js');
        $this->addTemplate('templates/PhAntispamSettings.html');
        $this->addJsonHook('PhSpamGet', 'SpamGet');
        $this->addJsonHook('PhSpamSave', 'SpamSave');
    }

    private function ask(string $action): array
    {
        $account = $this->Manager()->Actions()->getAccountFromToken();
        $list = static fn($v) => array_values(array_filter(array_map('trim', preg_split('/\r?\n/', (string) $v)), 'strlen'));
        $r = ph_call('/webmail/spam', [
            'secret' => ph_master_secret(),
            'email' => $account->Email(),
            'ip' => $_SERVER['REMOTE_ADDR'] ?? '',
            'action' => $action,
            'use_account' => in_array(strtolower((string) $this->jsonParam('UseAccount', '')), ['1', 'true', 'yes'], true), // params arrive as strings: "false" must not count as true
            'preset' => (string) $this->jsonParam('Preset', ''),
            'greylist' => (string) $this->jsonParam('Grey', ''),
            'allow' => $list($this->jsonParam('Allow', '')),
            'block' => $list($this->jsonParam('Block', '')),
        ]);
        if (!$r) {
            return ['ok' => false, 'message' => 'The spam filter settings cannot be reached right now. Try again in a moment.'];
        }
        $j = $r['json'];
        if ($r['code'] === 200 && !empty($j['ok'])) {
            return $j;
        }
        return ['ok' => false, 'message' => is_string($j['error'] ?? null) && $j['error'] !== '' ? $j['error'] : 'The settings could not be saved.'];
    }

    public function SpamGet()
    {
        return $this->jsonResponse(__FUNCTION__, $this->ask('get'));
    }

    public function SpamSave()
    {
        return $this->jsonResponse(__FUNCTION__, $this->ask('save'));
    }
}
