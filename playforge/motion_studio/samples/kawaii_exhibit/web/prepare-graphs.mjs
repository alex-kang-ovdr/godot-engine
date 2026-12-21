import { copyFileSync, mkdirSync, readFileSync } from 'node:fs';
import { resolve, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const local = fileURLToPath(new URL('../../../local/', import.meta.url));
const source = resolve(process.env.KAWAII_DEMO || 'D:/Git_OVDR/Master-Mono/sandbox-game/KawaiiDemo');
const parts = ['behavior', 'bt', 'character', 'layout', 'modifiers', 'st'];
for (const actor of ['GrayChan', 'Kano']) {
  const from = join(source, 'MotionGraphs', 'Kawaii_07_' + actor);
  const to = join(local, 'kawaii-map', actor);
  mkdirSync(to, { recursive: true });
  const read = part => JSON.parse(readFileSync(join(from, 'graph.' + part + '.json'), 'utf8'));
  const graph = read('modifiers');
  const machine = read('st');
  if (graph.version !== 6 || !graph.order.length || !machine.states[machine.initial] ||
      machine.id !== graph.id || read('character').id !== graph.id) throw Error('Invalid Motion Studio graph ' + actor);
  for (const part of parts) {
    const filename = 'graph.' + part + '.json';
    read(part);
    copyFileSync(join(from, filename), join(to, filename));
  }
  console.log(actor, graph.order.length, 'modifiers', machine.stateOrder.map(id => machine.states[id].name));
}
