const tabs = [...document.querySelectorAll('[role=tab]')];
const story = document.querySelector('#story');
const example = document.querySelector('#example img');
const workflows = [
  [story.querySelector('h3').textContent, story.querySelector('p').textContent, 'history-light.png', example.alt],
  ['Keep a few items in reach.', '⌘-click up to nine cards, then press ⌘D. Click or drag an item into another app. The window stays put as you switch apps.', 'shelf.png', 'Floating window with four items kept on screen'],
  ['One shortcut, one field at a time.', '⌘-click cards in the order you need them, then click Paste in Order or press ⇧Return. Press ⌘V for each next field. This workflow requires Accessibility permission.', 'sequence.png', 'Two cards selected in history, numbered #1 and #2, with the Paste in Order and Copy 2 Together buttons']
];
tabs.forEach((button, index) => {
  button.onclick = () => {
    tabs.forEach(tab => {
      tab.setAttribute('aria-selected', tab === button);
      tab.tabIndex = tab === button ? 0 : -1;
    });
    story.setAttribute('aria-labelledby', button.id);
    const [heading, body, src, alt] = workflows[index];
    story.querySelector('h3').textContent = heading;
    story.querySelector('p').textContent = body;
    example.src = src;
    example.alt = alt;
  };
  button.onkeydown = event => {
    const target = {ArrowLeft:(index+2)%3, ArrowRight:(index+1)%3, Home:0, End:2}[event.key];
    if (target === undefined) return;
    event.preventDefault();
    tabs[target].focus();
    tabs[target].click();
  };
});

const copyInstall = document.querySelector('.command button');
if (navigator.clipboard?.writeText) {
  const command = document.querySelector('.command code');
  const status = document.querySelector('.brew-help');
  let resetLabel;
  copyInstall.hidden = false;
  copyInstall.onclick = async () => {
    clearTimeout(resetLabel);
    try {
      await navigator.clipboard.writeText(command.textContent);
      copyInstall.textContent = 'Copied';
      status.textContent = '';
    } catch {
      copyInstall.textContent = 'Copy';
      const range = document.createRange();
      range.selectNodeContents(command);
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      status.textContent = 'Press ⌘C to copy the selected command.';
    }
    resetLabel = setTimeout(() => { copyInstall.textContent = 'Copy'; }, 2200);
  };
}
