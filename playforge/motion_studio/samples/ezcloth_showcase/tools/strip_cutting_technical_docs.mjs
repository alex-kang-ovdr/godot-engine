function removeElementById(html, tag, id) {
  const opening = new RegExp(`<${tag}\\b[^>]*\\bid=(['"])${id}\\1[^>]*>`, 'i');
  const match = opening.exec(html);
  if (!match) throw new Error(`Missing ${tag}#${id}`);
  const tokens = new RegExp(`<\\/?${tag}\\b[^>]*>`, 'gi');
  tokens.lastIndex = match.index;
  let depth = 0, token;
  while ((token = tokens.exec(html))) {
    if (token[0].startsWith('</')) depth--;
    else if (!token[0].endsWith('/>')) depth++;
    if (depth === 0) return html.slice(0, match.index) + html.slice(tokens.lastIndex).replace(/^\s*\r?\n/, '');
  }
  throw new Error(`Unclosed ${tag}#${id}`);
}

function removeUniqueRange(html, startMarker, endMarker, label) {
  const start = html.indexOf(startMarker);
  const end = start < 0 ? -1 : html.indexOf(endMarker, start + startMarker.length);
  if (start < 0 || end < 0 || html.indexOf(startMarker, start + startMarker.length) >= 0)
    throw new Error(`Missing or ambiguous ${label} block`);
  return html.slice(0, start) + html.slice(end);
}

export function stripCuttingTechnicalDocs(html) {
  let release = removeUniqueRange(
    html,
    '    #tech-docs-modal {',
    '    main {',
    'technical description CSS'
  );
  release = removeElementById(release, 'button', 'tech-docs-btn');
  release = removeElementById(release, 'div', 'tech-docs-modal');
  const titleHook = /^    find\('\[data-doc="collision"\]'\)\.title = '스프링, 파라미터, 뷰모드, 개발 API와 충돌 설정';\r?\n/m;
  if (!titleHook.test(release)) throw new Error('Missing technical description tab hook');
  release = release.replace(titleHook, '');
  release = removeUniqueRange(
    release,
    '    // 기술 설명 발표자료 모달 제어(현재 선택 도구에 맞춰 기본 발표자료 자동 선택)',
    '    retry.addEventListener',
    'technical description handlers'
  );
  release = release.replaceAll('./docs/img/loading-', './assets/loading-');
  const remaining = release.match(/tech-docs|data-doc|DOC_URLS|\.\/docs\//);
  if (remaining) throw new Error(`Technical description reference remains: ${remaining[0]}`);
  return release.replace('    /* 기술 설명 발표자료 버튼과 모달 뷰어 */', '').replaceAll('docs-btn', 'header-btn');
}
