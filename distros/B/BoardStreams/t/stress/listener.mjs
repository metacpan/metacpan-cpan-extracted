// The JavaScript client: listens on the channel, sends actions and
// requests all along, and reports what it saw when told to on stdin.
import { createInterface } from 'node:readline';
const [, , dist, url, channelName, who] = process.argv;
const { BoardStreams } = await import(dist);

const bs = new BoardStreams(url, { minDelay: 50, maxDelay: 500 });
const channel = bs.join(channelName);
const seen = { events: [], gaps: 0, states: 0, statuses: [], actions: [], requests: {}, connection: [] };
channel.events$.subscribe((event) => seen.events.push([event.seq, event.name, event.payload.id]));
channel.gaps$.subscribe(() => seen.gaps++);
channel.state$.subscribe(() => seen.states++);
channel.status$.subscribe((status) => seen.statuses.push(status));
bs.status$.subscribe((status) => seen.connection.push(status));

let n = 0;
let sending = true;
const tick = () => {
  if (!sending) return;
  const id = `${who}-a${++n}`;
  seen.actions.push(id);
  channel.action('mark', { id });
  const rid = `${who}-r${n}`;
  seen.requests[rid] = 'pending';
  channel.request('put', { id: rid }).then(
    (response) => { seen.requests[rid] = response === null ? "blank" : response.id === rid ? 'ok' : `odd:${JSON.stringify(response)}`; },
    (error) => { seen.requests[rid] = `error:${error.reason}`; },
  );
  setTimeout(tick, Number(process.env.TEST_STRESS_GAP) * 1000 * (0.5 + Math.random()));
};
tick();

for await (const line of createInterface({ input: process.stdin })) {
  if (line === 'quiesce') sending = false;
  if (line === 'report') {
    console.log(JSON.stringify({ ...seen, state: channel.state }));
    bs.close();
    process.exit(0);
  }
}
