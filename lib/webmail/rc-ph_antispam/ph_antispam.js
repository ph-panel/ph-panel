if (window.rcmail) {
  rcmail.addEventListener('init', function () {
    rcmail.register_command('plugin.ph_antispam-save', function () {
      if (rcmail.gui_objects.phspamform) {
        rcmail.gui_objects.phspamform.submit();
      }
    }, true);
    var follow = document.getElementById('ph-sp-follow');
    var rows = ['ph-sp-preset', 'ph-sp-grey', 'ph-sp-allow', 'ph-sp-block'];
    var sync = function () {
      rows.forEach(function (id) {
        var e = document.getElementById(id);
        if (e && follow) { e.disabled = follow.checked; }
      });
    };
    if (follow) { follow.addEventListener('change', sync); sync(); }
  });
}
