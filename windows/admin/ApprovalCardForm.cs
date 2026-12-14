// Caelestia-styled elevated approval card and non-blocking grant notice.
// Runs inside the elevated helper process so UIPI blocks normal-integrity input.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Caelestia.Admin {
    internal static class CardStyling {
        const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
        const int DWMWCP_ROUND = 2;

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

        static PrivateFontCollection fontCollection;
        static FontFamily rubikFamily;
        static FontFamily monoFamily;
        static bool fontsLoaded;

        public static void ApplyWin11RoundedCorners(IntPtr hwnd) {
            try {
                int pref = DWMWCP_ROUND;
                DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref pref, sizeof(int));
            } catch {}
        }

        public static Color ParseHex(string hex, Color fallback) {
            try { return ColorTranslator.FromHtml(hex); }
            catch { return fallback; }
        }

        public static GraphicsPath CreateRoundedRect(RectangleF bounds, float radius) {
            float d = radius * 2f;
            var path = new GraphicsPath();
            if (radius <= 0f) {
                path.AddRectangle(bounds);
                return path;
            }
            path.AddArc(bounds.X, bounds.Y, d, d, 180, 90);
            path.AddArc(bounds.Right - d, bounds.Y, d, d, 270, 90);
            path.AddArc(bounds.Right - d, bounds.Bottom - d, d, d, 0, 90);
            path.AddArc(bounds.X, bounds.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }

        static void EnsureFonts() {
            if (fontsLoaded) return;
            fontsLoaded = true;
            try {
                fontCollection = new PrivateFontCollection();
                string baseDir = AppDomain.CurrentDomain.BaseDirectory;
                string[] rubikPaths = new[] {
                    Path.Combine(baseDir, @"shell\assets\rubik\Rubik.ttf"),
                    Path.Combine(baseDir, @"assets\rubik\Rubik.ttf")
                };
                for (int i = 0; i < rubikPaths.Length; i++) {
                    if (File.Exists(rubikPaths[i])) {
                        fontCollection.AddFontFile(rubikPaths[i]);
                        break;
                    }
                }
                string[] monoPaths = new[] {
                    Path.Combine(baseDir, @"shell\assets\caskaydia-cove\CaskaydiaCoveNerdFont-Regular.ttf"),
                    Path.Combine(baseDir, @"assets\caskaydia-cove\CaskaydiaCoveNerdFont-Regular.ttf")
                };
                for (int i = 0; i < monoPaths.Length; i++) {
                    if (File.Exists(monoPaths[i])) {
                        fontCollection.AddFontFile(monoPaths[i]);
                        break;
                    }
                }
                foreach (var fam in fontCollection.Families) {
                    if (fam.Name.IndexOf("Rubik", StringComparison.OrdinalIgnoreCase) >= 0) rubikFamily = fam;
                    if (fam.Name.IndexOf("Caskaydia", StringComparison.OrdinalIgnoreCase) >= 0) monoFamily = fam;
                }
            } catch {}
        }

        public static Font UiFont(float sizePt, FontStyle style) {
            EnsureFonts();
            if (rubikFamily != null && rubikFamily.IsStyleAvailable(style))
                return new Font(rubikFamily, sizePt, style);
            return new Font("Segoe UI", sizePt, style);
        }

        public static Font MonoFont(float sizePt) {
            EnsureFonts();
            if (monoFamily != null && monoFamily.IsStyleAvailable(FontStyle.Regular))
                return new Font(monoFamily, sizePt, FontStyle.Regular);
            return new Font("Consolas", sizePt, FontStyle.Regular);
        }
    }

    internal sealed class PillButton : Control {
        readonly Color fillColor;
        readonly Color textColor;
        readonly Color borderColor;
        bool hovered;
        bool pressed;
        bool guardActive;

        public PillButton(string text, Color fill, Color fg, Color border) {
            Text = text;
            AccessibleName = text;
            fillColor = fill;
            textColor = fg;
            borderColor = border;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            Cursor = Cursors.Hand;
            Font = CardStyling.UiFont(9.5f, FontStyle.Bold);
            Height = 38;
        }

        public bool GuardActive {
            get { return guardActive; }
            set { guardActive = value; Invalidate(); }
        }

        protected override void OnMouseEnter(EventArgs e) { hovered = true; Invalidate(); base.OnMouseEnter(e); }
        protected override void OnMouseLeave(EventArgs e) { hovered = false; pressed = false; Invalidate(); base.OnMouseLeave(e); }
        protected override void OnMouseDown(MouseEventArgs e) { if (e.Button == MouseButtons.Left) { pressed = true; Invalidate(); } base.OnMouseDown(e); }
        protected override void OnMouseUp(MouseEventArgs e) { pressed = false; Invalidate(); base.OnMouseUp(e); }

        protected override void OnPaint(PaintEventArgs e) {
            var g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
            var rect = new RectangleF(1, 1, Width - 2, Height - 2);
            float radius = rect.Height / 2f;
            Color bg = fillColor;
            if (guardActive) {
                bg = Color.FromArgb(140, bg);
            } else if (pressed) {
                bg = ControlPaint.Dark(bg, 0.08f);
            } else if (hovered) {
                bg = ControlPaint.Light(bg, 0.08f);
            }
            using (var path = CardStyling.CreateRoundedRect(rect, radius)) {
                using (var brush = new SolidBrush(bg)) g.FillPath(brush, path);
                if (borderColor != Color.Transparent) {
                    using (var pen = new Pen(borderColor, 1f)) g.DrawPath(pen, path);
                }
            }
            Color fg = guardActive ? Color.FromArgb(160, textColor) : textColor;
            TextRenderer.DrawText(g, Text, Font, ClientRectangle, fg,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }
    }

    public sealed class ApprovalCardForm : Form {
        readonly CaelestiaPalette palette;
        readonly SessionLockChecker lockChecker;
        readonly int timeoutSeconds;
        readonly DateTime createdUtc;
        DateTime shownUtc = DateTime.MaxValue;
        readonly System.Windows.Forms.Timer tickTimer;
        readonly Label countdownLabel;
        readonly PillButton denyBtn;
        readonly PillButton allowOnceBtn;
        readonly PillButton allowGrantBtn;
        readonly Color cardBg;
        readonly Color borderCol;
        readonly Color codeBg;

        public ApprovalDecision Decision { get; private set; }

        public ApprovalCardForm(ExecRequest request, RequesterIdentity requester, CaelestiaPalette palette,
            SessionLockChecker lockChecker, int timeoutSeconds) {
            this.palette = palette ?? new CaelestiaPalette();
            this.lockChecker = lockChecker;
            this.timeoutSeconds = timeoutSeconds > 0 ? timeoutSeconds : AdminConstants.DefaultPromptTimeoutSeconds;
            this.createdUtc = DateTime.UtcNow;
            this.Decision = ApprovalDecision.Denied;

            cardBg = CardStyling.ParseHex(this.palette.SurfaceContainer, Color.FromArgb(38, 29, 32));
            borderCol = CardStyling.ParseHex(this.palette.OutlineVariant, Color.FromArgb(81, 67, 71));
            codeBg = CardStyling.ParseHex(this.palette.SurfaceContainerLowest, Color.FromArgb(19, 12, 14));
            Color onSurface = CardStyling.ParseHex(this.palette.OnSurface, Color.FromArgb(239, 223, 226));
            Color onSurfaceVar = CardStyling.ParseHex(this.palette.OnSurfaceVariant, Color.FromArgb(213, 194, 198));
            Color primary = CardStyling.ParseHex(this.palette.Primary, Color.FromArgb(255, 176, 202));
            Color onPrimary = CardStyling.ParseHex(this.palette.OnPrimary, Color.FromArgb(84, 29, 52));
            Color secCont = CardStyling.ParseHex(this.palette.SecondaryContainer, Color.FromArgb(90, 63, 72));
            Color onSecCont = CardStyling.ParseHex(this.palette.OnSecondaryContainer, Color.FromArgb(255, 217, 227));
            Color errCont = CardStyling.ParseHex(this.palette.ErrorContainer, Color.FromArgb(147, 0, 10));
            Color onErrCont = CardStyling.ParseHex(this.palette.OnErrorContainer, Color.FromArgb(255, 218, 214));

            Text = "Caelestia Admin Approval";
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            TopMost = true;
            ShowInTaskbar = true;
            BackColor = cardBg;
            DoubleBuffered = true;
            Width = 580;
            Height = 420;
            AcceptButton = null;
            CancelButton = null;

            string appName = (requester != null && !string.IsNullOrEmpty(requester.Name)) ? requester.Name : "Unknown app";
            string appDisplay = Path.GetFileNameWithoutExtension(appName);
            if (string.IsNullOrEmpty(appDisplay)) appDisplay = appName;

            var titleLabel = new Label {
                Text = "Admin approval required",
                Font = CardStyling.UiFont(14f, FontStyle.Bold),
                ForeColor = onSurface,
                BackColor = Color.Transparent,
                Location = new Point(24, 20),
                Size = new Size(430, 28)
            };
            Controls.Add(titleLabel);

            countdownLabel = new Label {
                Text = this.timeoutSeconds + "s",
                Font = CardStyling.UiFont(10f, FontStyle.Bold),
                ForeColor = primary,
                BackColor = Color.Transparent,
                TextAlign = ContentAlignment.MiddleRight,
                Location = new Point(470, 22),
                Size = new Size(86, 24)
            };
            Controls.Add(countdownLabel);

            var subLabel = new Label {
                Text = "Approve this elevated PowerShell 7 command?",
                Font = CardStyling.UiFont(9.5f, FontStyle.Regular),
                ForeColor = onSurfaceVar,
                BackColor = Color.Transparent,
                Location = new Point(24, 50),
                Size = new Size(532, 20)
            };
            Controls.Add(subLabel);

            int y = 82;
            AddField(ref y, "REQUESTER",
                string.Format("{0} (PID {1})\n{2}", appName, requester != null ? requester.Pid : 0,
                    requester != null ? (requester.ImagePath ?? "") : ""),
                onSurfaceVar, onSurface, 36);

            AddField(ref y, "PROCESS CHAIN",
                requester != null ? requester.FormatChain() : "",
                onSurfaceVar, onSurfaceVar, 20);

            AddField(ref y, "WORKING DIRECTORY",
                request != null ? (request.WorkingDirectory ?? "") : "",
                onSurfaceVar, onSurface, 20);

            int lineCount;
            string formattedCmd = CommandDisplayFormatter.FormatForCard(request != null ? (request.Command ?? "") : "", out lineCount);
            string lineWord = lineCount == 1 ? "line" : "lines";
            var cmdHeader = new Label {
                Text = "COMMAND (" + lineCount + " " + lineWord + ")",
                Font = CardStyling.UiFont(8f, FontStyle.Bold),
                ForeColor = onSurfaceVar,
                BackColor = Color.Transparent,
                Location = new Point(24, y),
                Size = new Size(532, 16)
            };
            Controls.Add(cmdHeader);
            y += 18;

            var cmdBox = new TextBox {
                Text = formattedCmd,
                ReadOnly = true,
                Multiline = true,
                ScrollBars = ScrollBars.Vertical,
                BorderStyle = BorderStyle.None,
                BackColor = codeBg,
                ForeColor = onSurface,
                Font = CardStyling.MonoFont(9.5f),
                Location = new Point(32, y + 8),
                Size = new Size(516, 76),
                TabStop = false,
                AccessibleName = "Command to execute"
            };
            var cmdPanel = new Panel {
                BackColor = codeBg,
                Location = new Point(24, y),
                Size = new Size(532, 92)
            };
            cmdBox.Location = new Point(10, 8);
            cmdBox.Size = new Size(512, 76);
            cmdPanel.Controls.Add(cmdBox);
            Controls.Add(cmdPanel);
            y += 104;

            if (Pwsh7CommandRunner.IsUsingPerUserPwsh7()) {
                var pwshWarn = new Label {
                    Text = "Warning: using per-user pwsh.exe (Program Files PowerShell 7 not found).",
                    Font = CardStyling.UiFont(8.25f, FontStyle.Bold),
                    ForeColor = onErrCont,
                    BackColor = errCont,
                    TextAlign = ContentAlignment.MiddleLeft,
                    Padding = new Padding(8, 0, 8, 0),
                    Location = new Point(24, y),
                    Size = new Size(532, 22)
                };
                Controls.Add(pwshWarn);
                y += 28;
            }

            var hintLabel = new Label {
                Text = "Enter never approves. Press Escape to deny. Grants expire after 15 min or when " + appDisplay + " exits.",
                Font = CardStyling.UiFont(8.25f, FontStyle.Regular),
                ForeColor = onSurfaceVar,
                BackColor = Color.Transparent,
                Location = new Point(24, y),
                Size = new Size(532, 18)
            };
            Controls.Add(hintLabel);
            y += 26;

            denyBtn = new PillButton("Deny", errCont, onErrCont, borderCol) {
                Location = new Point(24, y),
                Size = new Size(100, 38),
                GuardActive = true
            };
            denyBtn.Click += delegate { TryChoose(ApprovalDecision.Denied); };
            Controls.Add(denyBtn);

            allowOnceBtn = new PillButton("Allow once", secCont, onSecCont, Color.Transparent) {
                Location = new Point(136, y),
                Size = new Size(134, 38),
                GuardActive = true
            };
            allowOnceBtn.Click += delegate { TryChoose(ApprovalDecision.Once); };
            Controls.Add(allowOnceBtn);

            string grantText = "Allow " + appDisplay + " for 15 min";
            allowGrantBtn = new PillButton(grantText, primary, onPrimary, Color.Transparent) {
                Location = new Point(282, y),
                Size = new Size(274, 38),
                GuardActive = true
            };
            allowGrantBtn.Click += delegate { TryChoose(ApprovalDecision.Grant); };
            Controls.Add(allowGrantBtn);

            Height = y + 60;

            var area = Screen.PrimaryScreen.WorkingArea;
            Location = new Point(
                area.Left + (area.Width - Width) / 2,
                area.Top + (area.Height - Height) / 2);

            tickTimer = new System.Windows.Forms.Timer { Interval = 100 };
            tickTimer.Tick += OnTick;
        }

        void AddField(ref int y, string header, string value, Color headerCol, Color valueCol, int valueHeight) {
            Controls.Add(new Label {
                Text = header,
                Font = CardStyling.UiFont(8f, FontStyle.Bold),
                ForeColor = headerCol,
                BackColor = Color.Transparent,
                Location = new Point(24, y),
                Size = new Size(532, 15)
            });
            y += 16;
            Controls.Add(new Label {
                Text = value,
                Font = CardStyling.UiFont(9f, FontStyle.Regular),
                ForeColor = valueCol,
                BackColor = Color.Transparent,
                Location = new Point(24, y),
                Size = new Size(532, valueHeight),
                AutoEllipsis = true
            });
            y += valueHeight + 8;
        }

        protected override void OnHandleCreated(EventArgs e) {
            base.OnHandleCreated(e);
            CardStyling.ApplyWin11RoundedCorners(Handle);
        }

        protected override void OnShown(EventArgs e) {
            base.OnShown(e);
            shownUtc = DateTime.UtcNow;
            tickTimer.Start();
            Activate();
        }

        protected override void OnPaint(PaintEventArgs e) {
            base.OnPaint(e);
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            using (var pen = new Pen(borderCol, 1.5f)) {
                e.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
            }
        }

        protected override bool ProcessCmdKey(ref Message msg, Keys keyData) {
            // Enter must NEVER allow.
            if (keyData == Keys.Enter || keyData == Keys.Return) {
                return true;
            }
            // Escape always denies immediately.
            if (keyData == Keys.Escape) {
                Complete(ApprovalDecision.Denied);
                return true;
            }
            return base.ProcessCmdKey(ref msg, keyData);
        }

        void TryChoose(ApprovalDecision choice) {
            if (shownUtc == DateTime.MaxValue) return;
            if ((DateTime.UtcNow - shownUtc).TotalMilliseconds < AdminConstants.ClickGuardMilliseconds) return;
            Complete(choice);
        }

        void OnTick(object sender, EventArgs e) {
            if (shownUtc != DateTime.MaxValue) {
                double shownMs = (DateTime.UtcNow - shownUtc).TotalMilliseconds;
                if (shownMs >= AdminConstants.ClickGuardMilliseconds && denyBtn.GuardActive) {
                    denyBtn.GuardActive = false;
                    allowOnceBtn.GuardActive = false;
                    allowGrantBtn.GuardActive = false;
                }
            }
            if (lockChecker != null) {
                string reason;
                if (lockChecker.IsLocked(out reason)) {
                    Complete(ApprovalDecision.Locked);
                    return;
                }
            }
            double elapsed = (DateTime.UtcNow - createdUtc).TotalSeconds;
            int remaining = Math.Max(0, (int)Math.Ceiling(timeoutSeconds - elapsed));
            countdownLabel.Text = remaining + "s";
            if (elapsed >= timeoutSeconds) {
                Complete(ApprovalDecision.Timeout);
            }
        }

        void Complete(ApprovalDecision decision) {
            tickTimer.Stop();
            Decision = decision;
            Close();
        }
    }

    public sealed class GrantNoticeForm : Form {
        const int WS_EX_NOACTIVATE = 0x08000000;
        const int WS_EX_TOOLWINDOW = 0x00000080;
        const int WS_EX_TOPMOST = 0x00000008;

        readonly Color borderCol;
        readonly System.Windows.Forms.Timer closeTimer;

        public GrantNoticeForm(string appName, string command, CaelestiaPalette palette) {
            palette = palette ?? new CaelestiaPalette();
            Color bg = CardStyling.ParseHex(palette.SurfaceContainerHigh, Color.FromArgb(49, 40, 42));
            borderCol = CardStyling.ParseHex(palette.OutlineVariant, Color.FromArgb(81, 67, 71));
            Color fg = CardStyling.ParseHex(palette.OnSurface, Color.FromArgb(239, 223, 226));
            Color accent = CardStyling.ParseHex(palette.Primary, Color.FromArgb(255, 176, 202));

            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            ShowInTaskbar = false;
            TopMost = true;
            BackColor = bg;
            Width = 380;
            Height = 68;

            string appDisplay = Path.GetFileNameWithoutExtension(appName ?? "");
            if (string.IsNullOrEmpty(appDisplay)) appDisplay = appName ?? "App";
            string cmdPreview = (command ?? "").Replace('\r', ' ').Replace('\n', ' ').Trim();
            if (cmdPreview.Length > 64) cmdPreview = cmdPreview.Substring(0, 61) + "...";

            Controls.Add(new Label {
                Text = "Admin grant active  ·  " + appDisplay,
                Font = CardStyling.UiFont(9f, FontStyle.Bold),
                ForeColor = accent,
                BackColor = Color.Transparent,
                Location = new Point(16, 12),
                Size = new Size(348, 18),
                AutoEllipsis = true
            });
            Controls.Add(new Label {
                Text = cmdPreview,
                Font = CardStyling.MonoFont(8.5f),
                ForeColor = fg,
                BackColor = Color.Transparent,
                Location = new Point(16, 34),
                Size = new Size(348, 20),
                AutoEllipsis = true
            });

            var area = Screen.PrimaryScreen.WorkingArea;
            Location = new Point(area.Right - Width - 20, area.Top + 20);

            closeTimer = new System.Windows.Forms.Timer { Interval = 4000 };
            closeTimer.Tick += delegate { closeTimer.Stop(); Close(); };
        }

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override CreateParams CreateParams {
            get {
                var cp = base.CreateParams;
                cp.ExStyle |= WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST;
                return cp;
            }
        }

        protected override void OnHandleCreated(EventArgs e) {
            base.OnHandleCreated(e);
            CardStyling.ApplyWin11RoundedCorners(Handle);
        }

        protected override void OnShown(EventArgs e) {
            base.OnShown(e);
            closeTimer.Start();
        }

        protected override void OnPaint(PaintEventArgs e) {
            base.OnPaint(e);
            using (var pen = new Pen(borderCol, 1f)) {
                e.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
            }
        }
    }
}
