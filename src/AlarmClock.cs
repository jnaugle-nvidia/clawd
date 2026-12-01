using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Media;
using System.Text.RegularExpressions;
using System.Windows.Threading;

namespace Clawd
{
    // One countdown timer or alarm at a time. It keeps the wall-clock time it rings at (not a
    // number of seconds left), so it stays right across sleep, and it is saved in the settings
    // so it survives a restart. It runs on its own half-second timer rather than the pet's
    // frame loop, because that loop stops while he is paused.
    public class AlarmClock
    {
        readonly Settings cfg;
        readonly Overlay overlay;
        readonly DispatcherTimer timer;
        double startedWith;      // the timer's full length, seconds, for the 1-minute warning
        bool warned;
        double chimeT;
        SoundPlayer chime;

        // Called every tick while a timer runs, and when one starts, stops or rings, so the
        // tray tooltip can follow along.
        public Action Changed;

        const double ChimeEvery = 2.5;     // seconds between chimes while he's ringing
        const double MissedFor = 3600.0;   // a timer that rang while Clawd was closed still rings this late

        public AlarmClock(Settings cfg, Overlay overlay)
        {
            this.cfg = cfg;
            this.overlay = overlay;

            // Rang more than an hour ago, while Clawd wasn't running: too stale to shout about.
            if (cfg.TimerEnd > 0 && NowUnix() - cfg.TimerEnd > MissedFor) Clear();
            startedWith = Remaining;
            UpdateBubble();

            timer = new DispatcherTimer();
            timer.Interval = TimeSpan.FromSeconds(0.5);
            timer.Tick += delegate { Tick(0.5); };
            timer.Start();
        }

        // ---- state ----

        public bool Running { get { return cfg.TimerEnd > 0; } }
        public bool Ringing { get { return overlay.Pet.AlarmRinging; } }
        public string Label { get { return cfg.TimerLabel; } }

        public DateTime EndsAt
        {
            get { return new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc).AddSeconds(cfg.TimerEnd).ToLocalTime(); }
        }

        public double Remaining
        {
            get { return Running ? Math.Max(0, cfg.TimerEnd - NowUnix()) : 0; }
        }

        static double NowUnix()
        {
            return (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds;
        }

        // ---- commands ----

        public void Start(DateTime end, string label)
        {
            overlay.Pet.Acknowledge();                  // a new timer silences the old one
            cfg.TimerEnd = Math.Round((end.ToUniversalTime() - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalSeconds);
            cfg.TimerLabel = CleanLabel(label);
            cfg.Save();
            startedWith = Remaining;
            warned = false;
            UpdateBubble();

            overlay.Pet.SayText("timer set: " + Format(Remaining), 3);
            overlay.Pet.SetMood(Mood.Happy, 1.5);
            overlay.Pet.Emit(0, 4);
            if (Changed != null) Changed();
        }

        public void StartFor(double seconds, string label)
        {
            Start(DateTime.Now.AddSeconds(seconds), label);
        }

        // Cancels a timer that hasn't rung yet, or quiets one that's ringing.
        public void Stop()
        {
            bool was = Running;
            Clear();
            UpdateBubble();
            if (Ringing) overlay.Pet.Acknowledge();
            else if (was) overlay.Pet.SayText("timer cancelled", 2.5);
            if (Changed != null) Changed();
        }

        void Clear()
        {
            cfg.TimerEnd = 0;
            cfg.TimerLabel = "";
            cfg.Save();
        }

        // ---- ticking ----

        void Tick(double dt)
        {
            try
            {
                UpdateBubble();
                if (Running)
                {
                    double left = Remaining;
                    if (left <= 0) Ring();
                    else
                    {
                        // A heads-up a minute out, for timers long enough that you've forgotten them.
                        if (!warned && startedWith >= 300 && left <= 60)
                        {
                            warned = true;
                            overlay.Pet.SayText("1 minute left!", 3.5);
                            overlay.Pet.Emit(3, 1);
                        }
                        if (Changed != null) Changed();
                    }
                }

                if (Ringing)
                {
                    chimeT -= dt;
                    if (chimeT <= 0) { chimeT = ChimeEvery; if (!cfg.TimerSilent) Chime(); }
                }
            }
            catch { }
        }

        void Ring()
        {
            string label = cfg.TimerLabel;
            Clear();
            UpdateBubble();
            if (cfg.Paused) overlay.SetPaused(false);   // he can't tell you if he's hidden
            overlay.Pet.RingAlarm(label.Length == 0 ? "time's up!" : label + "!");
            chimeT = 0;
            if (Changed != null) Changed();
        }

        void Chime()
        {
            // A sound that ships with Windows: nothing to bundle.
            try
            {
                if (chime == null)
                {
                    string wav = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),
                                              @"Media\Windows Notify Calendar.wav");
                    if (File.Exists(wav)) { chime = new SoundPlayer(wav); chime.Load(); }
                }
                if (chime != null) chime.Play();
                else SystemSounds.Exclamation.Play();
            }
            catch { SystemSounds.Exclamation.Play(); }
        }

        // The countdown he holds up in his bubble: "4:32 left", or "tea 4:32".
        void UpdateBubble()
        {
            if (!Running) { overlay.Pet.TimerText = ""; return; }
            string t = Format(Remaining);
            overlay.Pet.TimerText = cfg.TimerLabel.Length == 0 ? t + " left" : cfg.TimerLabel + " " + t;
        }

        // ---- text ----

        // "4:05", "1:04:05".
        public static string Format(double seconds)
        {
            int s = (int)Math.Ceiling(seconds);
            int h = s / 3600, m = (s / 60) % 60, sec = s % 60;
            return h > 0 ? string.Format("{0}:{1:00}:{2:00}", h, m, sec)
                         : string.Format("{0}:{1:00}", m, sec);
        }

        // One line, short enough for his speech bubble.
        public static string CleanLabel(string s)
        {
            string one = (s ?? "").Replace("\r", " ").Replace("\n", " ").Trim();
            return one.Length <= 28 ? one : one.Substring(0, 27) + "…";
        }

        const string UnitPattern =
            @"(\d+(?:\.\d+)?)\s*(hours|hour|hrs|hr|h|minutes|minute|mins|min|m|seconds|second|secs|sec|s)?";

        // Reads what was typed into "Custom timer or alarm…":
        //   a length — "25", "25m", "1h30m", "1 hr 15 min", "90s" (a bare number is minutes)
        //   a time of day — "3:45pm", "7am", "15:45", "9:30" (the next time it comes round)
        // Anything with a colon or am/pm is a time of day. Returns null if it can't tell.
        public static DateTime? Parse(string text, DateTime now)
        {
            string t = (text ?? "").Trim().ToLowerInvariant();
            if (t.Length == 0) return null;

            Match clock = Regex.Match(t, @"^(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.?m\.?|p\.?m\.?|a|p)?$");
            if (clock.Success && (clock.Groups[2].Success || clock.Groups[3].Success))
                return ClockTime(clock, now);

            // A length: one or more number+unit pairs.
            if (!Regex.IsMatch(t, @"^(?:\s*" + UnitPattern + @"\s*,?)+$")) return null;
            double total = 0;
            foreach (Match m in Regex.Matches(t, UnitPattern))
            {
                double n;
                if (!double.TryParse(m.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out n))
                    return null;
                string unit = m.Groups[2].Value;
                if (unit.StartsWith("h")) total += n * 3600;
                else if (unit.StartsWith("s")) total += n;
                else total += n * 60;                   // "m", "min", or nothing at all
            }
            if (total < 1 || total > 24 * 3600) return null;
            return now.AddSeconds(Math.Round(total));
        }

        public static DateTime? Parse(string text) { return Parse(text, DateTime.Now); }

        static DateTime? ClockTime(Match g, DateTime now)
        {
            int hour = int.Parse(g.Groups[1].Value, CultureInfo.InvariantCulture);
            int minute = g.Groups[2].Success ? int.Parse(g.Groups[2].Value, CultureInfo.InvariantCulture) : 0;
            if (minute > 59) return null;

            string ampm = g.Groups[3].Value;
            List<int> candidates = new List<int>();
            if (ampm.StartsWith("a") || ampm.StartsWith("p"))
            {
                if (hour < 1 || hour > 12) return null;
                hour %= 12;
                if (ampm.StartsWith("p")) hour += 12;
                candidates.Add(hour);
            }
            else
            {
                if (hour > 23) return null;
                // "9:30" with no am/pm: whichever of 9:30 and 21:30 comes round first.
                if (hour >= 1 && hour <= 12) { candidates.Add(hour % 12); candidates.Add(hour % 12 + 12); }
                else candidates.Add(hour);
            }

            DateTime? best = null;
            foreach (int h in candidates)
            {
                DateTime d = now.Date.AddHours(h).AddMinutes(minute);
                if (d <= now) d = d.AddDays(1);
                if (best == null || d < best.Value) best = d;
            }
            return best;
        }
    }
}
