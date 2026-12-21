const tabs = [...document.querySelectorAll('[role=tab]')];
const story = document.querySelector('#story');
const example = document.querySelector('#example img');
const workflows = [
  [story.querySelector('h3').textContent, story.querySelector('p').textContent, 'history-light.png', example.alt],
  ['Keep a few clips in reach.', 'Select up to nine items and open a small floating window. Click or drag a clip into another app. The shelf stays put as you switch windows.', 'shelf.png', 'Floating shelf with four selected clips'],
  ['One shortcut, one field at a time.', 'Choose Paste in Order and select clips in the order you need them. Press ⌘V for each next field. This workflow requires Accessibility permission.', 'sequence.png', 'A name, email address and link numbered in paste order']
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

const dialog = document.querySelector('dialog');
const clips = [...dialog.querySelectorAll('.mini span')];
const source = [...dialog.querySelectorAll('.source span')];
const form = [...dialog.querySelectorAll('.destination div')];
const toggle = dialog.querySelector('#toggle');
const next = dialog.querySelector('#next');
const back = dialog.querySelector('#back');
const steps = [
  '⌘C copies Mira’s name from Contacts.',
  'A second ⌘C copies her email. Pastefin remembers both.',
  'Both copies move to a floating shelf that stays above other apps.',
  'In the registration form, one click on the shelf pastes her name.',
  'The next click pastes her email into the form.',
  'One more click pastes the same email again. No trip back to Contacts.'
];
let index = 0;
let timer;
function showStep(step, play) {
  clearTimeout(timer);
  index = step;
  const done = index === steps.length - 1;
  dialog.querySelector('#caption').textContent = (index + 1) + ' / ' + steps.length + '   ' + steps[index];
  source.forEach((row, i) => row.classList.toggle('lit', index === i));
  clips.forEach((row, i) => {
    row.classList.toggle('lit', index === 2 || (i === 0 ? index === 3 : index >= 4));
  });
  dialog.querySelector('.mini').classList.toggle('waiting', index < 2);
  form.forEach((field, i) => {
    field.classList.toggle('filled', index >= i + 3);
    field.classList.toggle('current', index === i + 3);
  });
  back.disabled = index === 0;
  next.disabled = done;
  toggle.textContent = done ? 'Replay' : play ? 'Pause' : 'Play';
  timer = play && !done ? setTimeout(() => showStep(index + 1, true), 3000) : null;
}
toggle.onclick = () => showStep(index === steps.length - 1 ? 0 : index, !timer);
back.onclick = () => showStep(index - 1, false);
next.onclick = () => showStep(index + 1, false);
document.querySelectorAll('[data-demo]').forEach(button => button.onclick = () => {
  showStep(0, !matchMedia('(prefers-reduced-motion: reduce)').matches);
  dialog.showModal();
});
dialog.onclose = () => clearTimeout(timer);
document.querySelector('#close').onclick = () => dialog.close();
dialog.onclick = event => {
  const bounds = dialog.getBoundingClientRect();
  if (event.target === dialog && (event.clientX < bounds.left || event.clientX > bounds.right ||
      event.clientY < bounds.top || event.clientY > bounds.bottom)) dialog.close();
};
