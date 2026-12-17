using System;
using System.IO;
using System.Diagnostics;
using System.Text;
using System.Net;
using System.Net.Sockets;
using System.Net.Security;
using System.Threading;
using System.Globalization;

public sealed class RateWindow
{
    readonly double[] recent = new double[4];
    int count;
    long baseline, previous;
    double start = -1, last;
    public double Seconds { get { return last - start; } }
    public double Mbps { get { return Seconds > 0 ? (previous - baseline) * 8e-6 / Seconds : 0; } }

    // t is measured from the first payload byte, not from socket creation.
    public bool Sample(double t, long bytes)
    {
        if (t < 1.5) return false;
        if (start < 0) { start = last = t; baseline = previous = bytes; return false; }
        if (t - last < 0.5) return false;
        recent[count++ % 4] = (bytes - previous) * 8e-6 / (t - last);
        last = t;
        previous = bytes;
        if (count < 4) return false;
        double mean = 0;
        foreach (double value in recent) mean += value / 4;
        if (mean <= 0) return false;
        foreach (double value in recent)
            if (Math.Abs(value - mean) > mean * 0.15) return false;
        return true;
    }

    public double Finish(double t, long bytes)
    {
        if (start < 0 || t - start < 0.5 || bytes <= baseline)
            throw new IOException("Недостаточно данных после разгона.");
        previous = bytes;
        last = t;
        return Mbps;
    }
}

public sealed class Adaptive
{
    const string Host = "speed.cloudflare.com";
    const int Size = 64000000;
    readonly TcpClient[] sockets = new TcpClient[4];
    readonly Thread[] threads = new Thread[4];
    long bytes;
    int active;
    volatile bool full;
    Exception failure;

    public static void ValidateHeader(string header)
    {
        var status = System.Text.RegularExpressions.Regex.Match(header, @"^HTTP/1\.1 ([0-9]{3}) ");
        if (!status.Success) throw new IOException("Неизвестный формат ответа HTTP.");
        if (status.Groups[1].Value != "200")
            throw new IOException("Сервер измерений вернул HTTP " + status.Groups[1].Value + ".");
        bool hasLength = false;
        foreach (string line in header.Split(new[] { "\r\n" }, StringSplitOptions.None))
        {
            if (line.StartsWith("Transfer-Encoding:", StringComparison.OrdinalIgnoreCase))
                throw new IOException("Неподдерживаемый способ передачи (Transfer-Encoding).");
            if (line.StartsWith("Content-Encoding:", StringComparison.OrdinalIgnoreCase))
                throw new IOException("Неподдерживаемая кодировка данных (Content-Encoding).");
            if (!line.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase)) continue;
            if (hasLength || line.Substring("Content-Length:".Length).Trim() != Size.ToString(CultureInfo.InvariantCulture))
                throw new IOException("Некорректный размер ответа (Content-Length).");
            hasLength = true;
        }
        if (!hasLength) throw new IOException("Сервер не указал размер ответа (Content-Length).");
    }

    void Download(TcpClient client, IPAddress peer)
    {
        try
        {
            client.Connect(peer, 443);
            using (var stream = new SslStream(client.GetStream()))
            {
                stream.AuthenticateAsClient(Host);
                byte[] request = Encoding.ASCII.GetBytes("GET /__down?bytes=" + Size +
                    " HTTP/1.1\r\nHost: " + Host + "\r\nAccept-Encoding: identity\r\nConnection: close\r\n\r\n");
                stream.Write(request, 0, request.Length);
                var buffer = new byte[65536];
                int end = 0;
                while (true)
                {
                    if (end == 16384) throw new IOException("Слишком длинный заголовок.");
                    int b = stream.ReadByte();
                    if (b < 0) throw new IOException("Ответ прерван.");
                    buffer[end++] = (byte)b;
                    if (end >= 4 && b == 10 && buffer[end-2] == 13 && buffer[end-3] == 10 && buffer[end-4] == 13) break;
                }
                ValidateHeader(Encoding.ASCII.GetString(buffer, 0, end));
                int total = 0;
                while (total < Size)
                {
                    int n = stream.Read(buffer, 0, Math.Min(Size - total, buffer.Length));
                    if (n == 0) throw new IOException("Загрузка прервалась.");
                    if (total == 0) Interlocked.Increment(ref active);
                    total += n;
                    Interlocked.Add(ref bytes, n);
                }
                full = true;
            }
        }
        catch (Exception ex) { Interlocked.CompareExchange(ref failure, ex, null); }
    }

    public static string Measure(IPAddress peer, IPAddress source, string stop)
    {
        return new Adaptive().Run(peer, source, stop);
    }

    string Run(IPAddress peer, IPAddress source, string stop)
    {
        var clock = Stopwatch.StartNew();
        var rate = new RateWindow();
        double first = -1;
        try
        {
            for (int i = 0; i < sockets.Length; i++)
            {
                var socket = new TcpClient(new IPEndPoint(source, 0));
                sockets[i] = socket;
                threads[i] = new Thread(() => Download(socket, peer)) { IsBackground = true };
                threads[i].Start();
            }
            while (true)
            {
                Thread.Sleep(20);
                if (File.Exists(stop)) throw new OperationCanceledException("Остановлено пользователем.");
                var error = Volatile.Read(ref failure);
                if (error != null) throw new IOException(error.Message, error);
                double now = clock.Elapsed.TotalSeconds;
                long received = Interlocked.Read(ref bytes);
                if (received > 0 && first < 0) first = now;
                bool stable = first >= 0 && rate.Sample(now - first, received) && Volatile.Read(ref active) == 4;
                if (!stable && !full && now < 10) continue;
                if (first < 0) throw new TimeoutException("Тайм-аут загрузки.");
                if (Volatile.Read(ref active) < 4) throw new IOException("Запустились не все потоки.");
                double speed = rate.Finish(now - first, received);
                return String.Format(CultureInfo.InvariantCulture,
                    "{0:F1} Мбит/с · {1:F2} с · {2:F1} МБ · {3}", speed, now, received / 1e6,
                    full ? "предел объёма потока" : stable ? "стабильно" : "лимит времени");
            }
        }
        finally
        {
            foreach (var socket in sockets) if (socket != null) socket.Close();
            foreach (var thread in threads) if (thread != null && thread.IsAlive) thread.Join(500);
        }
    }
}
