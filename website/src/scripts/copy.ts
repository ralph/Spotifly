// The hero's copy button for the Homebrew line. Without JavaScript, or without a clipboard, it stays hidden and
// the command is plain text to select.
const button = document.querySelector<HTMLButtonElement>('#copy');
const status = document.querySelector<HTMLElement>('#copied');
if (button && status && navigator.clipboard) {
  button.hidden = false;
  let reset: number | undefined;
  button.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(button.dataset.text ?? '');
    } catch {
      return;
    }
    button.querySelector('.copy-icon')?.classList.add('hidden');
    button.querySelector('.done-icon')?.classList.remove('hidden');
    status.textContent = 'Copied the Homebrew command.';
    clearTimeout(reset);
    reset = window.setTimeout(() => {
      button.querySelector('.copy-icon')?.classList.remove('hidden');
      button.querySelector('.done-icon')?.classList.add('hidden');
      status.textContent = '';
    }, 2000);
  });
}
