// Points the button at the disk image of the latest release. Without this, it goes to the
// release's page, so a failed request changes nothing.
fetch('https://api.github.com/repos/rrgmc/ai-account-switch/releases/latest')
  .then((answer) => (answer.ok ? answer.json() : Promise.reject(answer.status)))
  .then((release) => {
    const image = release.assets.find((asset) => asset.name.endsWith('-macos.dmg'));
    if (!image) return;
    document.getElementById('download').href = image.browser_download_url;
    const link = document.createElement('a');
    link.href = release.html_url;
    link.textContent = release.tag_name.replace(/^v/, 'Version ');
    document.getElementById('release').prepend(link, ', for ');
  })
  .catch(() => {});
