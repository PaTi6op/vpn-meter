using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class WindowOrder
{
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr hwnd, int command);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after,
        int x, int y, int width, int height, uint flags);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [StructLayout(LayoutKind.Sequential)] struct Point { public int X, Y; }
    [DllImport("user32.dll")] static extern bool ScreenToClient(IntPtr hwnd, ref Point point);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr hwnd, uint msg,
        IntPtr state, IntPtr coords, uint flags, uint timeout, out IntPtr result);

    public static bool TypeText(IntPtr hwnd, int processId, string text)
    {
        IntPtr result;
        foreach (char ch in text)
        {
            uint owner;
            if (char.IsControl(ch) || GetWindowThreadProcessId(hwnd, out owner) == 0 || owner != processId || IsIconic(hwnd)) return false;
            if (SendMessageTimeout(hwnd, 0x0102, new IntPtr(ch), IntPtr.Zero, 2, 1000, out result) == IntPtr.Zero) return false;
        }
        return true;
    }

    public static bool Scroll(IntPtr hwnd, int processId, int x, int y, int steps)
    {
        uint owner;
        if (GetWindowThreadProcessId(hwnd, out owner) == 0 || owner != processId || IsIconic(hwnd)) return false;
        IntPtr result;
        return SendMessageTimeout(hwnd, 0x020A, new IntPtr(steps * 120 << 16),
            new IntPtr((y << 16) | (x & 65535)), 2, 1000, out result) != IntPtr.Zero;
    }

    public static bool Press(IntPtr hwnd, int processId, int x, int y)
    {
        uint owner;
        if (GetWindowThreadProcessId(hwnd, out owner) == 0 || owner != processId || IsIconic(hwnd)) return false;
        var point = new Point { X = x, Y = y };
        if (!ScreenToClient(hwnd, ref point) || point.X < 0 || point.Y < 0) return false;
        var xy = new IntPtr((point.Y << 16) | point.X);
        IntPtr result;
        bool down = SendMessageTimeout(hwnd, 0x0201, new IntPtr(1), xy, 2, 1500, out result) != IntPtr.Zero;
        return SendMessageTimeout(hwnd, 0x0202, IntPtr.Zero, xy, 2, 1500, out result) != IntPtr.Zero && down;
    }

    public static bool Behind(IntPtr hwnd, int processId)
    {
        uint owner;
        if (GetWindowThreadProcessId(hwnd, out owner) == 0 || owner != processId) return false;
        if (IsIconic(hwnd))
        {
            ShowWindowAsync(hwnd, 4); // SW_SHOWNOACTIVATE
            for (int i = 0; i < 40 && IsIconic(hwnd); i++) Thread.Sleep(25);
        }
        // HWND_BOTTOM, SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS
        return !IsIconic(hwnd) && SetWindowPos(hwnd, new IntPtr(1), 0, 0, 0, 0, 0x4013);
    }

    public static void Minimize(IntPtr hwnd, int processId)
    {
        uint owner;
        if (GetWindowThreadProcessId(hwnd, out owner) != 0 && owner == processId)
            ShowWindowAsync(hwnd, 7); // SW_SHOWMINNOACTIVE
    }
}
