// Buttons without loading the page again, and state of the player.
// Without JavaScript, the buttons are ordinary forms, and the sliders are hidden.

'use strict';

const $ = id => document.getElementById (id);
const time = s => Math.floor (s / 60) + ':' + String (Math.floor (s % 60)).padStart (2, '0');

let timer, moving = false;

function show (s)
{
  $('title').textContent  = s.message || s.title || (s.playing ? '' : 'Stopped');
  $('artist').textContent = [s.artist, s.album].filter (x => x).join (' · ');

  const cover = $('cover');
  cover.hidden = ! s.cover;
  if (s.cover && (cover.getAttribute ('src') !== s.cover)) cover.src = s.cover;

  $('position').hidden = ! s.length;
  $('volume').hidden = (s.volume === null);

  if (! moving)
    {
      $('pos').max = s.length || 0;
      $('pos').value = s.pos || 0;
      $('level').value = s.volume || 0;
    }

  $('now').textContent    = (s.paused ? '❚❚ ' : '') + time (s.pos || 0);
  $('length').textContent = time (s.length || 0);
  $('percent').textContent = s.volume + ' %';

  for (const li of document.querySelectorAll ('li[data-file]'))
    li.classList.toggle ('on', li.dataset.file === s.file);

  const main = document.querySelector ('main > .cover');
  if (main) main.classList.toggle ('playing', main.getAttribute ('src') === s.cover);
}

async function ask (url, options)
{
  clearTimeout (timer);
  try
    {
      const r = await fetch (url, options);
      if (r.status === 401) { location.reload (); return; }
      if (r.ok) show (await r.json ());
      else $('title').textContent = await r.text ();
    }
  catch (e)
    {
      $('title').textContent = 'No answer from the server';
    }
  clearTimeout (timer);
  if (! document.hidden) timer = setTimeout (() => ask ('/state'), options ? 700 : 2000);
}

const send = url => ask (url + (url.includes ('?') ? '&' : '?') + 'json=1', {method: 'POST'});

document.addEventListener ('submit', e =>
{
  if ((e.target.id !== 'action') || ! e.submitter) return;
  e.preventDefault ();
  send (e.submitter.getAttribute ('formaction'));
});

for (const [id, url] of [['pos', '/seek?pos='], ['level', '/volume?level=']])
  {
    $(id).addEventListener ('input',  () => { moving = true; });
    $(id).addEventListener ('change', () => { moving = false; send (url + $(id).value); });
  }

document.addEventListener ('visibilitychange', () => { if (! document.hidden) ask ('/state'); });

ask ('/state');
