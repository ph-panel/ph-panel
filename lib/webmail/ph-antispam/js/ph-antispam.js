(rl => {
  if (!rl) return;
  const t = key => rl.i18n('PLUGIN_PH_ANTISPAM/' + key);
  class PhAntispamSettings {
    constructor() {
      this.loading = ko.observable(true);
      this.allowed = ko.observable(false);
      this.lists = ko.observable(true);
      this.useAccount = ko.observable(true);
      this.preset = ko.observable('balanced');
      this.grey = ko.observable('off');
      this.allow = ko.observable('');
      this.block = ko.observable('');
      this.summary = ko.observableArray([]);
      this.error = ko.observable('');
      this.done = ko.observable('');
      this.busy = ko.observable(false);
      this.load('PhSpamGet', {}, false);
    }
    apply(r) {
      this.allowed(!!r.allowed);
      this.lists(r.lists !== false);
      this.useAccount(!!r.use_account);
      this.preset(['relaxed', 'balanced', 'strict'].includes(r.choice) ? r.choice : 'balanced');
      this.grey(r.greylist === 'on' ? 'on' : 'off');
      this.allow(r.allow || '');
      this.block(r.block || '');
      this.summary((r.summary || []).slice(0, 3));
    }
    load(action, params, announce) {
      this.busy(true);
      rl.pluginRemoteRequest((iError, data) => {
        this.busy(false);
        this.loading(false);
        const r = data && data.Result;
        if (!iError && r && r.ok) {
          this.apply(r);
          if (announce) this.done(t('SAVED'));
        } else {
          this.error((r && r.message) || (r && r.error) || t('NOT_ALLOWED'));
        }
      }, action, params);
    }
    save() {
      this.error('');
      this.done('');
      this.load('PhSpamSave', { UseAccount: this.useAccount() ? '1' : '0', Preset: this.preset(), Grey: this.grey(), Allow: this.allow(), Block: this.block() }, true);
    }
  }
  rl.addSettingsViewModel(PhAntispamSettings, 'PhAntispamSettings', 'PLUGIN_PH_ANTISPAM/TAB_NAME', 'spam');
})(window.rl);
