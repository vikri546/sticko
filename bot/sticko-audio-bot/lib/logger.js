const ANSI = {
  reset: '\x1b[0m',
  dim: '\x1b[2m',
  cyan: '\x1b[36m',
  yellow: '\x1b[33m',
  red: '\x1b[31m',
};

const LEVEL_COLOR = {
  info: ANSI.cyan,
  warn: ANSI.yellow,
  error: ANSI.red,
};

export function formatLogTime(date = new Date()) {
  const hh = String(date.getHours()).padStart(2, '0');
  const mm = String(date.getMinutes()).padStart(2, '0');
  const ss = String(date.getSeconds()).padStart(2, '0');
  return `${hh}:${mm}:${ss}`;
}

export function formatLogLine(level, message, { date = new Date(), color = false } = {}) {
  const normLevel = LEVEL_COLOR[level] ? level : 'info';
  const time = formatLogTime(date);
  const label = normLevel.padEnd(5, ' ');
  const text = String(message ?? '')
    .replace(/\s*\r?\n\s*/g, ' ')
    .trim();
  if (!color) {
    return `[${time}] ${label} | ${text}`;
  }
  return `${ANSI.dim}[${time}]${ANSI.reset} ${LEVEL_COLOR[normLevel]}${label}${ANSI.reset} ${ANSI.dim}|${ANSI.reset} ${text}`;
}

function writeLog(level, args) {
  const stream = level === 'error' ? process.stderr : process.stdout;
  const useColor = Boolean(stream?.isTTY) && !process.env.NO_COLOR;
  const message = args
    .map((item) => (item instanceof Error ? item.message : String(item ?? '')))
    .filter((part) => part.length > 0)
    .join(' ');
  if (!message) return;
  stream.write(`${formatLogLine(level, message, { color: useColor })}\n`);
}

export const sysLog = {
  info: (...args) => writeLog('info', args),
  warn: (...args) => writeLog('warn', args),
  error: (...args) => writeLog('error', args),
};
