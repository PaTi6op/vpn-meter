import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { isIPv4 } from 'node:net';

const run = promisify(execFile);
const bytes = 25_000_000;

export function rate(sizes, elapsedMs, expected = bytes) {
  if (!sizes.length || sizes.some(n => n !== expected))
    throw new Error('Получены неполные данные. Замер отклонён.');
  if (!Number.isFinite(elapsedMs) || elapsedMs <= 0)
    throw new Error('Некорректная длительность.');
  return sizes.length * expected * 8 / (elapsedMs * 1000);
}

export function parseTransfer(output, remote, local) {
  const [size, status, peer, source] = output.trim().split('|');
  if (status !== '200' || (remote && (remote !== peer || local !== source)))
    throw new Error('Ответ или маршрут не соответствует замеру.');
  return Number(size);
}

async function download(remote, local, amount) {
  const { stdout } = await run('curl.exe', [
    '-q', '-4', '-fsS', '--max-time', amount === bytes ? '45' : '18', '--output', 'NUL',
    ...(remote ? ['--noproxy', '*', '--resolve', 'speed.cloudflare.com:443:' + remote,
      '--interface', local] : []),
    '--write-out', '%{size_download}|%{http_code}|%{remote_ip}|%{local_ip}',
    'https://speed.cloudflare.com/__down?bytes=' + amount
  ]);
  return parseTransfer(stdout, remote, local);
}

if (import.meta.main) {
  const quick = process.argv.at(-1) === '--quick';
  if (quick) process.argv.pop();
  const amount = quick ? 1_000_000 : bytes;
  console.log('Cloudflare · IPv4 · 4 потока · ' + amount * 4 / 1e6 + ' МБ');
  const start = performance.now();
  try {
    const [remote, local] = process.argv.slice(2);
    if (process.argv.length !== 2 && (process.argv.length !== 4 || !isIPv4(remote) || !isIPv4(local)))
      throw new Error('Нужны два IPv4-адреса или запуск без параметров.');
    const transfers = await Promise.allSettled(Array.from({ length: 4 }, () => download(remote, local, amount)));
    const sizes = transfers.map(result => {
      if (result.status === 'rejected') throw result.reason;
      return result.value;
    });
    const elapsed = performance.now() - start;
    console.log('Скачивание: ' + rate(sizes, elapsed, amount).toFixed(1) +
      ' Мбит/с за ' + (elapsed / 1000).toFixed(2) + ' с');
  } catch (error) {
    if (error.code) {
      const [received, status] = String(error.stdout || '').split('|');
      console.log('curl ' + error.code + ', HTTP ' + (status || '—') + ', байт ' + (received || 0));
    } else console.log(error.message);
    process.exitCode = 1;
  }
}
