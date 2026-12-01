using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using Microsoft.Win32;

namespace Clawd
{
    // Notification-area icon and menu. The icon is drawn at runtime, so there are no image files.
    public class Tray : IDisposable
    {
        const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        const string RunName = "Clawd";

        [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr h);

        readonly Settings cfg;
        readonly Overlay overlay;
        readonly AlarmClock alarm;
        readonly NotifyIcon icon;
        readonly ContextMenuStrip menu;
        IntPtr hIcon = IntPtr.Zero;

        ToolStripMenuItem miFollow, miPerch, miPerchOn, miChatty, miThrough, miPause, miStartup;
        ToolStripMenuItem miDance, miGlitch, miClaude, miActivity;
        ToolStripMenuItem miClaudeStatus, miConnect, miDisconnect;
        ToolStripMenuItem miSmall, miMedium, miLarge, miXLarge, miHuge;
        ToolStripMenuItem miTimerStatus, miTimerStop, miTimerSilent;
        string shownTip = "";

        // Preset lengths in the Timer submenu.
        static readonly string[] PresetNames =
            { "1 minute", "5 minutes", "10 minutes", "15 minutes", "25 minutes", "30 minutes", "1 hour" };
        static readonly double[] PresetSeconds = { 60, 300, 600, 900, 1500, 1800, 3600 };

        public Tray(Settings cfg, Overlay overlay, AlarmClock alarm)
        {
            this.cfg = cfg;
            this.overlay = overlay;
            this.alarm = alarm;

            menu = new ContextMenuStrip();
            menu.ShowImageMargin = false;

            ToolStripMenuItem title = new ToolStripMenuItem("Clawd");
            title.Enabled = false;
            menu.Items.Add(title);
            menu.Items.Add(new ToolStripSeparator());

            Add("Come here", delegate { overlay.Pet.ComeHere(); });
            Add("Say something", delegate { overlay.Pet.Speak(); });
            Add("Dance!", delegate { overlay.Pet.ForceDance(); });

            // Timer: presets, a custom length or time of day, and a way to stop it.
            ToolStripMenuItem timerItem = new ToolStripMenuItem("Timer");
            miTimerStatus = new ToolStripMenuItem("No timer running");
            miTimerStatus.Enabled = false;
            miTimerStop = new ToolStripMenuItem("Cancel timer");
            miTimerStop.Click += delegate { alarm.Stop(); };
            timerItem.DropDownItems.Add(miTimerStatus);
            timerItem.DropDownItems.Add(miTimerStop);
            timerItem.DropDownItems.Add(new ToolStripSeparator());
            for (int i = 0; i < PresetNames.Length; i++)
            {
                double secs = PresetSeconds[i];
                ToolStripMenuItem mi = new ToolStripMenuItem(PresetNames[i]);
                mi.Click += delegate { alarm.StartFor(secs, ""); };
                timerItem.DropDownItems.Add(mi);
            }
            timerItem.DropDownItems.Add(new ToolStripSeparator());
            ToolStripMenuItem custom = new ToolStripMenuItem("Custom timer or alarm…");
            custom.Click += delegate { AskCustomTimer(); };
            timerItem.DropDownItems.Add(custom);
            timerItem.DropDownItems.Add(new ToolStripSeparator());
            miTimerSilent = new ToolStripMenuItem("Silent (no chime)");
            miTimerSilent.Click += delegate
            {
                cfg.TimerSilent = !cfg.TimerSilent;
                cfg.Save();
                miTimerSilent.Checked = cfg.TimerSilent;
            };
            timerItem.DropDownItems.Add(miTimerSilent);
            menu.Items.Add(timerItem);
            menu.Items.Add(new ToolStripSeparator());

            miFollow = Add("Follow my cursor", delegate
            {
                cfg.FollowCursor = !cfg.FollowCursor;
                cfg.Save();
            });
            miPerch = Add("Perch on windows", delegate
            {
                cfg.Perch = !cfg.Perch;
                cfg.Save();
            });

            // Filled in when it opens, so the list is the windows that are actually there now.
            miPerchOn = new ToolStripMenuItem("Perch on");
            miPerchOn.DropDownItems.Add(new ToolStripMenuItem("…"));   // an empty submenu never opens
            miPerchOn.DropDownOpening += delegate { RebuildPerchMenu(); };
            menu.Items.Add(miPerchOn);

            miDance = Add("Dance to music", delegate
            {
                cfg.Dance = !cfg.Dance;
                cfg.Save();
            });
            miGlitch = Add("Hologram glitch", delegate
            {
                cfg.Glitch = !cfg.Glitch;
                cfg.Save();
            });
            miChatty = Add("Chatty", delegate
            {
                cfg.Chatty = !cfg.Chatty;
                cfg.Save();
            });
            miThrough = Add("Click through pet", delegate
            {
                cfg.ClickThrough = !cfg.ClickThrough;
                overlay.ApplyClickThrough();
                cfg.Save();
            });

            // Claude Code: hook it up, and choose what he does about it.
            ToolStripMenuItem claude = new ToolStripMenuItem("Claude Code");
            miClaudeStatus = new ToolStripMenuItem("");
            miClaudeStatus.Enabled = false;
            miConnect = new ToolStripMenuItem("Connect");
            miConnect.Click += delegate
            {
                string err = ClaudeHooks.Connect();
                if (err != null) { ShowError(err); return; }
                overlay.Pet.SayText("hooked up to claude!", 3.5);
                overlay.Pet.SetMood(Mood.Happy, 2);
                overlay.Pet.Emit(1, 4);
            };
            miDisconnect = new ToolStripMenuItem("Disconnect");
            miDisconnect.Click += delegate
            {
                string err = ClaudeHooks.Disconnect();
                if (err != null) { ShowError(err); return; }
                overlay.Pet.SayText("unhooked from claude", 3);
            };
            miActivity = new ToolStripMenuItem("Show what Claude is doing");
            miActivity.Click += delegate
            {
                cfg.ClaudeActivity = !cfg.ClaudeActivity;
                cfg.Save();
            };
            miClaude = new ToolStripMenuItem("Alert when Claude needs you");
            miClaude.Click += delegate
            {
                cfg.ClaudeAlert = !cfg.ClaudeAlert;
                cfg.Save();
                if (!cfg.ClaudeAlert) overlay.Pet.AcknowledgeClaude();
            };
            claude.DropDownItems.Add(miClaudeStatus);
            claude.DropDownItems.Add(miConnect);
            claude.DropDownItems.Add(miDisconnect);
            claude.DropDownItems.Add(new ToolStripSeparator());
            claude.DropDownItems.Add(miActivity);
            claude.DropDownItems.Add(miClaude);
            menu.Items.Add(claude);

            ToolStripMenuItem size = new ToolStripMenuItem("Size");
            miSmall = SizeItem(size, "Small", 0.72);
            miMedium = SizeItem(size, "Medium", 1.0);
            miLarge = SizeItem(size, "Large", 1.45);
            miXLarge = SizeItem(size, "Extra large", 2.2);   // big enough to spot across the room
            miHuge = SizeItem(size, "Huge", 3.0);
            menu.Items.Add(size);

            menu.Items.Add(new ToolStripSeparator());
            miPause = Add("Pause", delegate { overlay.SetPaused(!cfg.Paused); });
            miStartup = Add("Start with Windows", delegate { SetStartup(!IsStartupEnabled()); });
            menu.Items.Add(new ToolStripSeparator());
            Add("Quit", delegate { Quit(); });

            menu.Opening += delegate { Refresh(); };

            icon = new NotifyIcon();
            icon.Icon = BuildIcon(32);
            icon.Text = "Clawd";
            icon.Visible = true;
            icon.ContextMenuStrip = menu;
            icon.MouseDoubleClick += delegate(object s, MouseEventArgs e)
            {
                if (e.Button == MouseButtons.Left) overlay.Pet.ComeHere();
            };

            alarm.Changed = ShowCountdown;
            ShowCountdown();
        }

        // ---- timer ----

        // One box for both kinds: a length ("25m", "1h30m") or a time of day ("3:45pm").
        void AskCustomTimer()
        {
            using (Form f = new Form())
            {
                f.Text = "Set a timer or alarm";
                f.FormBorderStyle = FormBorderStyle.FixedDialog;
                f.MaximizeBox = false;
                f.MinimizeBox = false;
                f.StartPosition = FormStartPosition.CenterScreen;
                f.TopMost = true;
                f.AutoScaleMode = AutoScaleMode.Font;
                f.ClientSize = new Size(320, 168);

                System.Windows.Forms.Label help = new System.Windows.Forms.Label();
                help.Text = "How long, like 25m, 1h30m or 90s.\nOr a time of day, like 3:45pm or 15:45.";
                help.SetBounds(12, 10, 296, 36);
                TextBox when = new TextBox();
                when.SetBounds(12, 52, 296, 24);
                System.Windows.Forms.Label forLabel = new System.Windows.Forms.Label();
                forLabel.Text = "What's it for? (optional)";
                forLabel.SetBounds(12, 82, 296, 18);
                TextBox label = new TextBox();
                label.SetBounds(12, 102, 296, 24);
                Button ok = new Button();
                ok.Text = "Start";
                ok.SetBounds(152, 134, 75, 26);
                Button cancel = new Button();
                cancel.Text = "Cancel";
                cancel.DialogResult = DialogResult.Cancel;
                cancel.SetBounds(233, 134, 75, 26);

                ok.Click += delegate
                {
                    DateTime? end = AlarmClock.Parse(when.Text);
                    if (end == null)
                    {
                        help.Text = "Couldn't read \"" + when.Text + "\".\nTry 25m, 1h30m, 90s, 3:45pm or 15:45.";
                        when.Focus();
                        when.SelectAll();
                        return;
                    }
                    alarm.Start(end.Value, label.Text);
                    f.DialogResult = DialogResult.OK;
                };

                f.Controls.AddRange(new Control[] { help, when, forLabel, label, ok, cancel });
                f.AcceptButton = ok;
                f.CancelButton = cancel;
                f.Shown += delegate { f.Activate(); when.Focus(); };
                f.ShowDialog();
            }
        }

        // The countdown in the tray icon's tooltip, while a timer runs.
        void ShowCountdown()
        {
            string tip = alarm.Running ? "Clawd — " + AlarmClock.Format(alarm.Remaining) + " left" : "Clawd";
            if (tip == shownTip) return;
            shownTip = tip;
            icon.Text = tip.Length <= 63 ? tip : tip.Substring(0, 63);    // NotifyIcon's limit
            RefreshTimer();
        }

        string TimerStatus()
        {
            if (alarm.Ringing) return "Ringing";
            if (!alarm.Running) return "No timer running";
            string what = alarm.Label.Length == 0 ? "" : alarm.Label.Replace("&", "&&") + " — ";
            return what + AlarmClock.Format(alarm.Remaining) + " left (rings at " + alarm.EndsAt.ToString("t") + ")";
        }

        void RefreshTimer()
        {
            miTimerStatus.Text = TimerStatus();
            miTimerStop.Text = alarm.Ringing ? "Stop alarm" : "Cancel timer";
            miTimerStop.Enabled = alarm.Running || alarm.Ringing;
            miTimerSilent.Checked = cfg.TimerSilent;
        }

        static void ShowError(string text)
        {
            System.Windows.Forms.MessageBox.Show(text, "Clawd couldn't change your Claude Code settings",
                MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }

        ToolStripMenuItem Add(string text, EventHandler onClick)
        {
            ToolStripMenuItem mi = new ToolStripMenuItem(text);
            mi.Click += onClick;
            menu.Items.Add(mi);
            return mi;
        }

        ToolStripMenuItem SizeItem(ToolStripMenuItem parent, string text, double scale)
        {
            ToolStripMenuItem mi = new ToolStripMenuItem(text);
            mi.Click += delegate
            {
                cfg.Scale = scale;
                overlay.ApplyScale();
                overlay.Pet.Emit(0, 8);
                cfg.Save();
            };
            parent.DropDownItems.Add(mi);
            return mi;
        }

        // ---- "Perch on" window list ----

        void RebuildPerchMenu()
        {
            Pet pet = overlay.Pet;

            // The pet's own 0.3s poll is frozen while the menu is tracking, so rescan here or
            // the list would be whatever was on screen when the menu opened.
            pet.Watcher.Poll();

            miPerchOn.DropDownItems.Clear();

            IntPtr pinned = pet.PinnedWindow;
            ToolStripMenuItem any = new ToolStripMenuItem("Any window (roam)");
            any.Checked = pinned == IntPtr.Zero;
            any.Click += delegate { pet.Unpin(); };
            miPerchOn.DropDownItems.Add(any);
            miPerchOn.DropDownItems.Add(new ToolStripSeparator());

            List<DeskWindow> windows = pet.Watcher.Windows;
            if (windows.Count == 0)
            {
                ToolStripMenuItem none = new ToolStripMenuItem("No windows open");
                none.Enabled = false;
                miPerchOn.DropDownItems.Add(none);
                return;
            }

            for (int i = 0; i < windows.Count; i++)
            {
                DeskWindow w = windows[i];
                ToolStripMenuItem mi = new ToolStripMenuItem(Label(w));
                mi.Checked = w.Hwnd == pinned;
                mi.Tag = w.Hwnd;                    // the handle, not the row: the list can move
                mi.Click += OnPerchOnWindow;
                miPerchOn.DropDownItems.Add(mi);
            }
        }

        void OnPerchOnWindow(object sender, EventArgs e)
        {
            ToolStripMenuItem mi = sender as ToolStripMenuItem;
            if (mi == null || !(mi.Tag is IntPtr)) return;
            DeskWindow w = overlay.Pet.Watcher.Find((IntPtr)mi.Tag);
            if (w == null) return;
            if (!cfg.Perch) { cfg.Perch = true; cfg.Save(); }   // picking a window implies perching
            overlay.Pet.PinTo(w);
        }

        // The full title bar text, so two windows of one app are told apart by the document
        // they have open.
        static string Label(DeskWindow w)
        {
            string t = (w.Title == null ? "" : w.Title).Trim();
            if (t.Length == 0) t = w.AppName;
            if (t.Length == 0) t = "Window";
            if (t.Length > 54) t = t.Substring(0, 53).TrimEnd() + "…";
            return t.Replace("&", "&&");     // a lone & is a keyboard mnemonic in a menu
        }

        void Refresh()
        {
            miFollow.Checked = cfg.FollowCursor;
            miPerch.Checked = cfg.Perch;
            miDance.Checked = cfg.Dance;
            miGlitch.Checked = cfg.Glitch;
            miClaude.Checked = cfg.ClaudeAlert;
            miActivity.Checked = cfg.ClaudeActivity;
            switch (ClaudeHooks.CurrentStatus())
            {
                case ClaudeHookStatus.Connected:
                    miClaudeStatus.Text = "Connected";
                    miConnect.Text = "Reconnect";
                    miDisconnect.Enabled = true;
                    break;
                case ClaudeHookStatus.Outdated:
                    miClaudeStatus.Text = "Connected to an old copy of Clawd";
                    miConnect.Text = "Repair connection";
                    miDisconnect.Enabled = true;
                    break;
                default:
                    miClaudeStatus.Text = "Not connected";
                    miConnect.Text = "Connect";
                    miDisconnect.Enabled = false;
                    break;
            }
            miChatty.Checked = cfg.Chatty;
            miThrough.Checked = cfg.ClickThrough;
            miPause.Checked = cfg.Paused;
            miStartup.Checked = IsStartupEnabled();
            miSmall.Checked = cfg.Scale < 0.85;
            miMedium.Checked = cfg.Scale >= 0.85 && cfg.Scale < 1.2;
            miLarge.Checked = cfg.Scale >= 1.2 && cfg.Scale < 1.8;
            miXLarge.Checked = cfg.Scale >= 1.8 && cfg.Scale < 2.6;
            miHuge.Checked = cfg.Scale >= 2.6;
            RefreshTimer();
        }

        public void ShowMenu()
        {
            Refresh();
            menu.Show(Control.MousePosition);
        }

        // ---- start with Windows ----

        static string ExePath
        {
            get { return System.Reflection.Assembly.GetExecutingAssembly().Location; }
        }

        public static bool IsStartupEnabled()
        {
            try
            {
                using (RegistryKey k = Registry.CurrentUser.OpenSubKey(RunKey, false))
                {
                    if (k == null) return false;
                    object v = k.GetValue(RunName);
                    return v != null;
                }
            }
            catch { return false; }
        }

        void SetStartup(bool on)
        {
            try
            {
                using (RegistryKey k = Registry.CurrentUser.OpenSubKey(RunKey, true))
                {
                    if (k == null) return;
                    if (on) k.SetValue(RunName, "\"" + ExePath + "\"");
                    else k.DeleteValue(RunName, false);
                }
            }
            catch { }
        }

        // ---- runtime-drawn icon ----

        public Icon BuildIcon(int size)
        {
            Bitmap bmp = new Bitmap(size, size, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.None;      // pixel art: no antialiasing
                g.PixelOffsetMode = PixelOffsetMode.Half;
                g.Clear(Color.Transparent);

                float u = size / 12.6f;
                float cx = size / 2f;
                float cy = size / 2f - 0.5f * u;           // sprite spans -4..+5 units

                using (SolidBrush coral = new SolidBrush(Color.FromArgb(0xD9, 0x77, 0x57)))
                    foreach (RectangleF r in CrabRects(u))
                        g.FillRectangle(coral, Snap(cx + r.X), Snap(cy + r.Y),
                                        Snap(r.Width), Snap(r.Height));

                float e = Math.Max(1f, Snap(u * 1.7));
                using (SolidBrush ink = new SolidBrush(Color.FromArgb(0x18, 0x14, 0x12)))
                {
                    g.FillRectangle(ink, Snap(cx - 2.6f * u - e / 2), Snap(cy - 2.05f * u - e / 2), e, e);
                    g.FillRectangle(ink, Snap(cx + 2.6f * u - e / 2), Snap(cy - 2.05f * u - e / 2), e, e);
                }
            }

            IntPtr h = bmp.GetHicon();
            hIcon = h;
            Icon ic = Icon.FromHandle(h);
            bmp.Dispose();
            return ic;
        }

        static float Snap(double v) { return (float)Math.Round(v); }

        // Clawd's silhouette on the unit grid, matching Character.BuildParts.
        public static RectangleF[] CrabRects(float u)
        {
            System.Collections.Generic.List<RectangleF> l = new System.Collections.Generic.List<RectangleF>();
            l.Add(new RectangleF(-5 * u, -4 * u, 10 * u, 7 * u));     // body
            l.Add(new RectangleF(-6 * u, -2 * u, 1 * u, 2 * u));      // left claw
            l.Add(new RectangleF(5 * u, -2 * u, 1 * u, 2 * u));       // right claw
            float[] lx = new float[] { -5f, -2.25f, 0.5f, 3.25f };
            for (int i = 0; i < 4; i++)
                l.Add(new RectangleF(lx[i] * u, 3 * u, 1.75f * u, 2 * u));
            l.Add(new RectangleF(-0.5f * u, 3 * u, 1 * u, 1 * u));    // shallow middle notch
            return l.ToArray();
        }

        void Quit()
        {
            Dispose();
            System.Windows.Application.Current.Shutdown();
        }

        public void Dispose()
        {
            try
            {
                icon.Visible = false;
                icon.Dispose();
                menu.Dispose();
                if (hIcon != IntPtr.Zero) { DestroyIcon(hIcon); hIcon = IntPtr.Zero; }
            }
            catch { }
        }
    }
}
