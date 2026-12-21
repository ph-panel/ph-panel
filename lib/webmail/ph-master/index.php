<?php
// PH-PANEL: master-user login for the panel's one-time sign-in [25].
require_once '/opt/phpanel/webmail/ph-redeem.php';

class PhMasterPlugin extends \RainLoop\Plugins\AbstractPlugin
{
    const NAME = 'PH-PANEL sign-in';
    const VERSION = '1.3';
    const DESCRIPTION = 'Opens mailboxes from the panel without their passwords and shows their contacts.';

    public function Init(): void
    {
        $this->addHook('imap.before-connect', 'imapBefore');
        $this->addHook('smtp.before-connect', 'smtpBefore');
        $this->addHook('filter.app-data', 'appData');
        // the address book is always the one of the mailbox on this server: its sync settings are not changed from webmail
        $this->addHook('json.before-SaveContactsSyncData', 'fixedSync');
        $this->addHook('json.before-TestContactsSyncData', 'fixedSync');
    }

    public function fixedSync(): void
    {
        throw new \RainLoop\Exceptions\ClientException(\RainLoop\Notifications::ContactsSyncError, null, 'The address book is set up by the panel.');
    }

    // The sign-in of a mailbox to the local contacts listener: a value made from the panel's secret and the address, accepted for that
    // mailbox's own address book only (the secret itself is never stored with the contacts settings).
    private static function contactsPassword(string $email): string
    {
        return 'ph-dav-' . hash_hmac('sha256', "contacts\0" . $email, ph_master_secret());
    }

    // Contacts: every signed-in mailbox gets its address book from the panel's CardDAV server (the same contacts phones and desktop programs use),
    // with nothing to set up. The session of the mailbox is the proof of who it is, so the sign-in to the local listener uses a value the panel
    // derives for that mailbox; only while the calendar and contact server is installed (webmail/contacts-on exists).
    public function appData($bAdmin, &$aAppData)
    {
        if ($bAdmin || empty($aAppData['Auth']) || !is_file('/opt/phpanel/webmail/contacts-on') || ph_master_secret() === '') {
            return;
        }
        try {
            $actions = $this->Manager()->Actions();
            $account = $actions->getAccountFromToken(false);
            if (!$account) {
                return;
            }
            $email = strtolower($account->Email());
            $data = ['Mode' => 1, 'Url' => 'http://127.0.0.1:8095/dav/addressbooks/' . $email . '/default/', 'User' => $email, 'Password' => self::contactsPassword($email)];
            if (!empty($aAppData['ContactsSync']) && is_array($aAppData['ContactsSync'])) {
                $actions->setContactsSyncData($account, $data);
                $aAppData['ContactsSync'] = ['Mode' => 1, 'Url' => $data['Url'], 'User' => $email, 'Password' => '********', 'Interval' => $aAppData['ContactsSync']['Interval'] ?? 20];
            }
        } catch (\Throwable $e) {
            \SnappyMail\Log::warning('PH-PANEL', 'contacts: ' . $e->getMessage());
        }
    }

    private function isMaster($account): bool
    {
        $s = ph_master_secret();
        return $s !== '' && hash_equals($s, (string) $account->ImapPass());
    }

    // The master user is accepted only from 127.0.0.1, and only with the full address in front of it. Whatever domain
    // file SnappyMail would pick for the address (it writes some of its own, with "localhost" and short logins), the
    // panel's sign-in always talks to this machine over IPv4 and never shortens the address.
    private function local($settings, int $port, int $type): void
    {
        $settings->host = '127.0.0.1';
        $settings->port = $port;
        // SnappyMail 3.3 keeps the connection security as an enum, earlier releases as a number
        $settings->type = enum_exists('MailSo\\Net\\Enumerations\\ConnectionSecurityType')
            ? \MailSo\Net\Enumerations\ConnectionSecurityType::from($type) : $type;
        $settings->shortLogin = false;
        $settings->lowerLogin = true;
        $settings->stripLogin = '';
    }

    public function imapBefore($account, $client, $settings): void
    {
        if ($this->isMaster($account)) {
            $this->local($settings, 143, 0);
            $settings->username = $account->Email() . '*' . PH_MASTER_USER;
        }
    }

    public function smtpBefore($account, $client, $settings): void
    {
        if ($this->isMaster($account)) {
            $this->local($settings, 587, 2);
            $settings->username = $account->Email() . '*' . PH_MASTER_USER;
        }
    }
}
