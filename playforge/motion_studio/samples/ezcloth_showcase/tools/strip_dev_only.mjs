import { readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

// Whole-line markers work in HTML, CSS, JavaScript and GDScript.
export function stripDevOnly(source, name) {
  const output = [];
  let inside = false, blocks = 0;
  for (const line of source.split(/\r?\n/)) {
    const marker = line.match(/^\s*(?:<!--|\/\*|\/\/|#)\s*DEV_ONLY_(BEGIN|END)\s*(?:-->|\*\/)?\s*$/);
    if (marker) {
      if (inside === (marker[1] === 'BEGIN')) throw Error(name + ' unmatched ' + marker[1]);
      inside = !inside;
      if (inside) blocks++;
    } else if (!inside) output.push(line);
  }
  if (!blocks || inside) throw Error(name + ' missing or incomplete DEV_ONLY block');
  const text = output.join('\n');
  const leak = text.match(/DEV_ONLY|bone-panel|bone_tune|deform-btn|graph_metrics|api\/cutting-profile|localStorage|sim-graph-|soft-controls|data-soft|walk-secondary-row|walk-params-|walk_settings|walk_region_view|landing_preview|landing_weight|walk_preview|chest_mapping|chest-mapping|soft_toggle|soft_mask['"]\s*[,)]|graph_open|graph_close|ez_curve_|saveGraphs|graph_saved/);
  if (leak) throw Error(name + ' contains editor code: ' + leak[0]);
  return text;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const [input, output] = process.argv.slice(2);
  if (resolve(input) === resolve(output)) throw Error('Use a separate export stage');
  writeFileSync(output, stripDevOnly(readFileSync(input, 'utf8'), input));
}
