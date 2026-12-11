// Optimiseur PC - interface WPF
// Créé par Cédric Boboch
// Compilé avec le compilateur C# intégré à Windows (voir Construire.bat). Syntaxe C# 5.
using System;
using System.Collections.Generic;
using System.Management;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Threading;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Input;

[assembly: AssemblyTitle("Optimiseur PC")]
[assembly: AssemblyProduct("Optimiseur PC")]
[assembly: AssemblyVersion("1.9.4.2")]
[assembly: AssemblyFileVersion("1.9.4.2")]
[assembly: AssemblyCompany("Cédric Boboch")]
[assembly: AssemblyCopyright("© 2026 Cédric Boboch")]
[assembly: AssemblyDescription("Optimiseur PC - créé par Cédric Boboch")]

namespace OptimiseurPC
{
    public static class Programme
    {
        [STAThread]
        public static void Main(string[] args)
        {
            bool reduit = false, apresMaj = false;
            foreach (string a in args)
            {
                if (a.Equals("/reduit", StringComparison.OrdinalIgnoreCase)) reduit = true;
                if (a.Equals("/apresmaj", StringComparison.OrdinalIgnoreCase)) apresMaj = true;
                if (a.Equals("famille", StringComparison.OrdinalIgnoreCase) || a.Equals("public", StringComparison.OrdinalIgnoreCase)) Fenetre.EditionDemandee = a.ToLowerInvariant();
            }

            // Une seule instance : si l'Optimiseur tourne déjà, on lui demande de se montrer
            bool nouveau;
            System.Threading.Mutex verrou = new System.Threading.Mutex(true, "OptimiseurPC_CedricBoboch_Instance", out nouveau);
            System.Threading.EventWaitHandle signal = new System.Threading.EventWaitHandle(false, System.Threading.EventResetMode.AutoReset, "OptimiseurPC_CedricBoboch_Afficher");
            if (!nouveau && apresMaj)
            {
                // Redémarrage après une mise à jour : on attend que l'ancienne version se ferme
                try { nouveau = verrou.WaitOne(30000); } catch (System.Threading.AbandonedMutexException) { nouveau = true; }
            }
            if (!nouveau) { signal.Set(); return; }

            Application app = new Application();
            app.ShutdownMode = ShutdownMode.OnExplicitShutdown;
            app.DispatcherUnhandledException += (s, e) =>
            {
                MessageBox.Show("Erreur inattendue :\n" + e.Exception.Message, "Optimiseur PC", MessageBoxButton.OK, MessageBoxImage.Error);
                e.Handled = true;
            };
            Fenetre f;
            try { f = new Fenetre(); }
            catch (Exception ex)
            {
                // v1.9.3 : une erreur au démarrage est écrite dans un fichier au lieu de fermer l'Optimiseur sans rien dire
                try { File.WriteAllText(Path.Combine(Path.GetTempPath(), "OptimiseurPC_erreur_demarrage.txt"), ex.ToString()); } catch { }
                MessageBox.Show("L'Optimiseur n'a pas pu démarrer :\n" + ex.Message, "Optimiseur PC", MessageBoxButton.OK, MessageBoxImage.Error);
                return;
            }
            System.Threading.Thread veille = new System.Threading.Thread(() =>
            {
                while (true) { signal.WaitOne(); f.Win.Dispatcher.BeginInvoke(new Action(() => f.Montrer())); }
            });
            veille.IsBackground = true;
            veille.Start();
            if (!reduit) f.Win.Show();
            else
            {
                app.Dispatcher.BeginInvoke(new Action(() => f.Bulle("Optimiseur PC est prêt", "Il tourne en arrière-plan. Double-clique sur son icône près de l'horloge pour l'ouvrir.")), System.Windows.Threading.DispatcherPriority.ApplicationIdle);
                app.Dispatcher.BeginInvoke(new Action(async () => await f.Initialiser()), System.Windows.Threading.DispatcherPriority.ApplicationIdle);
            }
            app.Run();
            GC.KeepAlive(verrou);
        }
    }

    public class Etape
    {
        public string Action, Arg, Libelle;
        public Etape(string action, string arg, string libelle) { Action = action; Arg = arg; Libelle = libelle; }
    }

    public class Fenetre
    {
        public Window Win;
        public const string VersionApp = "1.9.4.2";
        string dossier, moteur, journal;
        bool occupe, pointFait, portable;
        string gpuCible = "", vendorId = "", vendorUrl = "";
        int phaseLibre = 0; double libreAvant = 0;
        TextBlock cibleResultatLibre;
        List<Button> boutons = new List<Button>();
        List<UIElement> pages = new List<UIElement>();
        StringBuilder extensions = new StringBuilder();
        double cGain = 0;
        int nbFantomes = 0;
        Dictionary<string, int> fantomesParClasse = new Dictionary<string, int>();
        StringBuilder fiche = new StringBuilder();
        StackPanel grilleSys;
        Dictionary<string, Grid> barresDisques = new Dictionary<string, Grid>();
        Dictionary<string, WrapPanel> legendesDisques = new Dictionary<string, WrapPanel>();

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int val, int size);

        public static string EditionDemandee;

        public Fenetre()
        {
            dossier = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
            Directory.CreateDirectory(Path.Combine(dossier, "Journaux"));
            Directory.CreateDirectory(Path.Combine(dossier, "Sauvegardes"));
            journal = Path.Combine(dossier, "Journaux", "journal_" + DateTime.Now.ToString("yyyy-MM-dd_HH-mm-ss") + ".txt");
            moteur = ExtraireMoteur();

            string theme = LireReglage("Theme", "sombre");
            Clair = theme == "clair" || (theme == "auto" && WindowsEnClair());
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("Interface.xaml"))
            using (StreamReader rd = new StreamReader(s, Encoding.UTF8))
            {
                Win = (Window)XamlReader.Parse(XamlAuTheme(rd.ReadToEnd()));
            }
            Win.SourceInitialized += (o, e) =>
            {
                try { int v = Clair ? 0 : 1; DwmSetWindowAttribute(new WindowInteropHelper(Win).Handle, 20, ref v, 4); } catch { }
            };
            Brancher();
            InitLangues();
            AfficherVersion();
            DemarrerSurveillance();
            CreerIconeNotification();
            DemarrerDetectionUsb();
            DemarrerAssistantMaj();
            Win.Loaded += async (o, e) => await Initialiser();
        }

        // Tout ce qui se fait au démarrage. Appelé à l'ouverture de la fenêtre, OU tout de suite si l'Optimiseur démarre réduit
        // près de l'horloge (sinon les correctifs d'une mise à jour attendraient que quelqu'un ouvre la fenêtre).
        bool initFait;
        public async Task Initialiser()
        {
            if (initFait) return;
            initFait = true;
            // v1.9.4.1 : correctifs de la nouvelle version, appliqués une seule fois et sans rien demander
            if (LireReglage("Correctifs", "") != VersionApp)
            {
                await Executer("Mise à niveau", false, new Etape("MiseANiveau", null, "Application des correctifs de la version " + VersionApp));
                EcrireReglage("Correctifs", VersionApp);
            }

                Log("Optimiseur PC v" + VersionApp + " — créé par Cédric Boboch. Dossier : " + dossier);
                // v1.9.3 : toutes les vérifications rapides dans UN SEUL PowerShell (au lieu d'une douzaine)
                avAutre = ""; outils.Clear(); C<StackPanel>("spTools").Children.Clear();
                await Executer("Démarrage", false, new Etape("Lot", "Protection;Filtre:etat;Surveillance:etat;ClamEtat;Entretien:etat;Rapport:etat;SauvegardeAuto:etat;VpnEtat;AutoDemarrage:etat;ModeJeuEtat;DefenderEtat;OutilsListe", "Lecture de l'état du PC"));
                DemarrerSurveillanceProtection();
                await Analyser();
                // Les listes des programmes au démarrage et des disques se chargent quand on ouvre leur page
                string edition = EditionDemandee ?? LireReglage("Edition", "public");
                if (EditionDemandee != null || LireReglage("ConfigAuto", "") != "1.9")
                {
                    await Executer("Configuration automatique", false, new Etape("ConfigAuto", edition, "Réglage automatique de la protection et de l'entretien"));
                    EcrireReglage("ConfigAuto", "1.9"); EcrireReglage("Edition", edition);
                    await Executer("États", false, new Etape("Lot", "Filtre:etat;Entretien:etat;Rapport:etat;Surveillance:etat;ClamEtat;Protection", "Lecture de l'état du PC"));
                    await Analyser();
                }
                else if (LireReglage("ConfigCorrectif", "") != "1")
                {
                    // La 1.9 et la 1.9.1 sautaient le retrait des antivirus d'essai et la protection maximale : on les refait une fois
                    await Executer("Configuration automatique", false, new Etape("ConfigAuto", "correctif", "Protection maximale et retrait des antivirus d'essai"));
                    await Lancer("Protection", null);
                }
                EcrireReglage("ConfigCorrectif", "1");
        }

        T C<T>(string nom) where T : class { return Win.FindName(nom) as T; }

        // ----------------------------------------------- icône près de l'horloge
        System.Windows.Forms.NotifyIcon icone;
        bool quitter, bulleMontree;

        void CreerIconeNotification()
        {
            icone = new System.Windows.Forms.NotifyIcon();
            try { icone.Icon = System.Drawing.Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location); } catch { icone.Icon = System.Drawing.SystemIcons.Application; }
            icone.Text = "Optimiseur PC — Cédric Boboch";
            icone.Visible = true;
            icone.DoubleClick += (o, e) => Montrer();
            System.Windows.Forms.ContextMenuStrip menu = new System.Windows.Forms.ContextMenuStrip();
            menu.Items.Add("Ouvrir l'Optimiseur", null, (o, e) => Montrer());
            menu.Items.Add("Me faire aider à distance", null, async (o, e) => { Montrer(); await DemanderAide(true); });
            menu.Items.Add(new System.Windows.Forms.ToolStripSeparator());
            menu.Items.Add("Quitter", null, (o, e) => Quitter());
            icone.ContextMenuStrip = menu;

            // La croix réduit près de l'horloge au lieu de fermer
            Win.Closing += (o, e) =>
            {
                if (quitter) return;
                e.Cancel = true;
                Win.Hide();
                if (!bulleMontree) { Bulle("L'Optimiseur reste disponible", "Il est réduit près de l'horloge. Clic droit sur son icône > Quitter pour le fermer complètement."); bulleMontree = true; }
            };
        }

        public void Bulle(string titre, string texte)
        {
            try { icone.ShowBalloonTip(5000, titre, texte, System.Windows.Forms.ToolTipIcon.Info); } catch { }
        }

        public void Montrer()
        {
            if (!Win.IsVisible) Win.Show();
            if (Win.WindowState == WindowState.Minimized) Win.WindowState = WindowState.Normal;
            Win.Activate();
            Win.Topmost = true; Win.Topmost = false;
        }

        void Redemarrer()
        {
            try { Process.Start(new ProcessStartInfo(Process.GetCurrentProcess().MainModule.FileName, "/apresmaj") { UseShellExecute = true }); } catch { return; }
            Quitter();
        }

        void Quitter()
        {
            if (tachesDisque.Count > 0 && MessageBox.Show(Win, T("Une opération sur un disque est en cours. Quitter l'Optimiseur l'arrête (le disque peut rester à moitié effacé ou réparé).") + "\n\n" + T("Quitter quand même ?"), "Optimiseur PC", MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            foreach (TacheDisque td in new List<TacheDisque>(tachesDisque.Values)) ArreterTache(td);
            quitter = true;
            try { icone.Visible = false; icone.Dispose(); } catch { }
            Application.Current.Shutdown();
        }

        string ExtraireMoteur()
        {
            string d = Path.Combine(Path.GetTempPath(), "OptimiseurPC");
            Directory.CreateDirectory(d);
            string p = Path.Combine(d, "Moteur.ps1");
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("Moteur.ps1"))
            using (FileStream f = File.Create(p)) { s.CopyTo(f); }
            return p;
        }

        // ------------------------------------------------------------ navigation
        HashSet<string> dejaCharge = new HashSet<string>();
        static readonly string[] navsPrincipaux = { "navDash", "navAv", "navClean", "navGames", "navFamille", "navSettings" };

        void Brancher()
        {
            string[] navs = { "navDash", "navClean", "navStart", "navAv", "navQuar", "navSec", "navPrivacy", "navVpn", "navFamille", "navRescue", "navTools", "navDrivers", "navDisk", "navGames", "navTrouble", "navSystem", "navPerf", "navRepair", "navSettings" };
            string[] pgs = { "pageDash", "pageClean", "pageStart", "pageAv", "pageQuar", "pageSec", "pagePrivacy", "pageVpn", "pageFamille", "pageRescue", "pageTools", "pageDrivers", "pageDisk", "pageGames", "pageTrouble", "pageSystem", "pagePerf", "pageRepair", "pageSettings" };
            for (int i = 0; i < navs.Length; i++)
            {
                UIElement page = C<UIElement>(pgs[i]);
                pages.Add(page);
                RadioButton rb = C<RadioButton>(navs[i]);
                rb.Checked += (o, e) => { foreach (UIElement p in pages) p.Visibility = Visibility.Collapsed; page.Visibility = Visibility.Visible; AnimerEntree(page, 0); };
                if (Array.IndexOf(navsPrincipaux, navs[i]) < 0) rb.Checked += (o, e) => { C<CheckBox>("chkAvances").IsChecked = true; };
            }
            // v1.9.3 : pages lourdes chargées seulement à la première ouverture
            C<RadioButton>("navStart").Checked += async (o, e) => { if (dejaCharge.Add("start")) await RemplirDemarrage(); };
            C<RadioButton>("navDisk").Checked += async (o, e) => { if (dejaCharge.Add("disk")) await LireDisques(); };
            // v1.9.4.1 : journal technique masqué par défaut (bouton « Détails techniques »)
            Button btnJ = C<Button>("btnJournal");
            Action majJournal = () => { bool v = LireReglage("Journal", "0") == "1"; C<TextBox>("txtLog").Visibility = v ? Visibility.Visible : Visibility.Collapsed; btnJ.Content = T(v ? "Masquer les détails techniques" : "Détails techniques"); };
            btnJ.Click += (o, e) => { EcrireReglage("Journal", LireReglage("Journal", "0") == "1" ? "0" : "1"); majJournal(); };
            Win.Loaded += (o, e) => majJournal();
            // v1.9.4.1 : « Quoi de neuf ? » une seule fois après une mise à jour
            Win.Loaded += (o, e) => Win.Dispatcher.BeginInvoke(new Action(QuoiDeNeuf), DispatcherPriority.ApplicationIdle);
            // v1.9.4.1 : apparence (le changement s'applique au redémarrage de l'Optimiseur, fait tout seul)
            string themeActuel = LireReglage("Theme", "sombre");
            C<RadioButton>(themeActuel == "clair" ? "rbThemeClair" : themeActuel == "auto" ? "rbThemeAuto" : "rbThemeSombre").IsChecked = true;
            foreach (string[] tv in new[] { new[] { "rbThemeSombre", "sombre" }, new[] { "rbThemeClair", "clair" }, new[] { "rbThemeAuto", "auto" } })
            {
                string valeur = tv[1];
                C<RadioButton>(tv[0]).Checked += (o, e) =>
                {
                    if (LireReglage("Theme", "sombre") == valeur) return;
                    EcrireReglage("Theme", valeur);
                    if (MessageBox.Show(Win, T("L'Optimiseur doit redémarrer pour changer d'apparence. Redémarrer maintenant ?"), "Optimiseur PC", MessageBoxButton.YesNo, MessageBoxImage.Question) == MessageBoxResult.Yes)
                        Redemarrer();
                };
            }
            // v1.9.3 : menu court + « Outils avancés » repliable
            CheckBox chkAv = C<CheckBox>("chkAvances");
            chkAv.Checked += (o, e) => { C<StackPanel>("spAvances").Visibility = Visibility.Visible; C<TextBlock>("chevAvances").Text = "\uE70D"; };
            chkAv.Unchecked += (o, e) => { C<StackPanel>("spAvances").Visibility = Visibility.Collapsed; C<TextBlock>("chevAvances").Text = "\uE76C"; };
            Button btnDet = C<Button>("btnDetails");
            btnDet.Click += (o, e) =>
            {
                StackPanel det = C<StackPanel>("spDetails");
                bool ouvrir = det.Visibility != Visibility.Visible;
                det.Visibility = ouvrir ? Visibility.Visible : Visibility.Collapsed;
                btnDet.Content = T(ouvrir ? "Masquer les détails" : "Afficher les détails");
                if (ouvrir) AnimerEntree(det, 0);
            };

            PreparerHero();
            DemarrerJeuAuto();
            // résumé de l'entretien : vérifié une minute après le démarrage, puis toutes les heures
            DispatcherTimer minuterieResume = new DispatcherTimer { Interval = TimeSpan.FromMinutes(1) };
            minuterieResume.Tick += (o, e) => { minuterieResume.Interval = TimeSpan.FromHours(1); ResumeEntretien(); };
            minuterieResume.Start();
            // ---------------- Protection et quarantaine
            Bouton("btnProtReparer", async () => await Executer("Protection", false, new Etape("ProtectionReparer", null, "Réparation de la protection")));
            Bouton("btnProtQuar", async () => { C<RadioButton>("navQuar").IsChecked = true; await Task.FromResult(0); });
            Bouton("btnQuarMaj", async () => await ListerQuarantaine());
            C<RadioButton>("navQuar").Checked += async (o, e) => await ListerQuarantaine();
            Bouton("btnBig", async () =>
            {
                C<StackPanel>("spBig").Children.Clear();
                C<Border>("cardBig").Visibility = Visibility.Visible;
                await Executer("Plus gros dossiers", false, new Etape("GrosDossiers", null, "Recherche des plus gros dossiers"));
            });
            Bouton("btnAll", async () => await ToutOptimiser());

            Bouton("btnClean", async () =>
            {
                List<Etape> l = new List<Etape>();
                if (Coche("chkTemp")) l.Add(new Etape("Temp", null, "Fichiers temporaires"));
                if (Coche("chkWinClean")) l.Add(new Etape("NettoyageWindows", null, "Nettoyage de disque Windows"));
                if (Coche("chkWU")) l.Add(new Etape("CacheWU", null, "Cache Windows Update"));
                if (Coche("chkSxS")) l.Add(new Etape("WinSxS", null, "Composants Windows"));
                if (Coche("chkBin"))
                {
                    if (!Confirmer("Vider la corbeille ? Les fichiers qu'elle contient seront supprimés définitivement.")) return;
                    l.Add(new Etape("Corbeille", null, "Corbeille"));
                }
                if (l.Count == 0) return;
                await AvecMesureEspace(C<TextBlock>("txtCleanResult"), "Nettoyage", l);
            });

            Bouton("btnStartRefresh", async () => await RemplirDemarrage());

            Bouton("btnAdwScan", async () =>
            {
                C<StackPanel>("spAdw").Children.Clear(); extensions.Clear();
                C<TextBlock>("txtExt").Text = ""; C<TextBlock>("txtAdw").Text = "";
                await Executer("Analyse anti-adware", false, new Etape("AdwareScan", null, "Recherche d'adwares et de PUP"));
                if (extensions.Length > 0) { C<TextBlock>("txtExtTitle").Visibility = Visibility.Visible; C<TextBlock>("txtExt").Text = extensions.ToString(); }
            });
            Bouton("btnPua", async () => await Executer("Protection PUP", true, new Etape("DefenderPUA", null, "Activation du blocage des PUP")));
            Bouton("btnMsert", async () =>
            {
                if (!Confirmer("Télécharger Microsoft Safety Scanner (≈200 Mo, site officiel de Microsoft) et lancer une analyse rapide ?\n\nLes menaces trouvées seront supprimées automatiquement. Durée : 10 à 30 minutes.")) return;
                await Executer("Microsoft Safety Scanner", false, new Etape("SafetyScanner", "quick", "Analyse Microsoft Safety Scanner"));
            });
            Bouton("btnAdwClam", async () =>
            {
                C<StackPanel>("spAdwClam").Children.Clear();
                C<TextBlock>("txtAdwClam").Text = "Analyse en cours (10 à 40 minutes)…"; C<TextBlock>("txtAdwClam").Foreground = Brush("#9A9AB0");
                await Executer("Anti-adware", false, new Etape("ClamPua", null, "Analyse anti-adware ClamAV"));
            });
            Bouton("btnAdwCleaner", async () => { Ouvrir("https://fr.malwarebytes.com/adwcleaner/"); await Task.FromResult(0); });

            Bouton("btnDefOffline", async () =>
            {
                if (!Confirmer("Le PC va REDÉMARRER dans quelques secondes pour l'analyse hors ligne (≈15 min).\nEnregistre ton travail et ferme tes programmes.\n\nContinuer ?")) return;
                await Executer("Analyse hors ligne", false, new Etape("DefenderOffline", null, "Analyse Microsoft Defender hors ligne"));
            });
            Bouton("btnWinRE", async () =>
            {
                if (!Confirmer("Le PC va redémarrer sur l'environnement de récupération Windows.\nEnregistre ton travail avant.\n\nContinuer ?")) return;
                await Executer("Récupération", false, new Etape("WinRE", null, "Redémarrage en mode récupération"));
            });
            Bouton("btnVT", async () =>
            {
                Microsoft.Win32.OpenFileDialog d = new Microsoft.Win32.OpenFileDialog();
                d.Filter = "Tous les fichiers|*.*";
                if (d.ShowDialog(Win) != true) return;
                Statut("Calcul de l'empreinte...");
                string f = d.FileName;
                string h = await Task.Run(() =>
                {
                    using (System.Security.Cryptography.SHA256 sha = System.Security.Cryptography.SHA256.Create())
                    using (FileStream fs = File.OpenRead(f))
                        return BitConverter.ToString(sha.ComputeHash(fs)).Replace("-", "").ToLowerInvariant();
                });
                Log("");
                Log("▶ VirusTotal : " + f);
                Log("  SHA-256 : " + h);
                Log("  Si VirusTotal ne connaît pas ce fichier, tu peux l'envoyer toi-même depuis sa page d'accueil.");
                Statut("Rapport VirusTotal ouvert dans le navigateur.");
                Ouvrir("https://www.virustotal.com/gui/file/" + h);
            });
            Bouton("btnVentoy", async () => { if (!LancerOutil("ventoy")) Ouvrir("https://www.ventoy.net/en/download.html"); await Task.FromResult(0); });
            Bouton("btnEset", async () => { Ouvrir("https://www.eset.com/int/support/sysrescue/"); await Task.FromResult(0); });
            Bouton("btnKrd", async () => { Ouvrir("https://support.kaspersky.com/krd18"); await Task.FromResult(0); });

            Bouton("btnDisks", async () => await LireDisques());
            Bouton("btnHasleo", async () => { Ouvrir("https://www.easyuefi.com/disk-clone/disk-clone-home.html"); await Task.FromResult(0); });
            Bouton("btnRescuezilla", async () => { Ouvrir("https://rescuezilla.com/download"); await Task.FromResult(0); });
            Bouton("btnClonezilla", async () => { Ouvrir("https://clonezilla.org/downloads.php"); await Task.FromResult(0); });
            Bouton("btnSamsung", async () => { Ouvrir("https://semiconductor.samsung.com/consumer-storage/support/tools/"); await Task.FromResult(0); });
            Bouton("btnExtendC", async () =>
            {
                if (!Confirmer("Agrandir C: pour utiliser tout l'espace libre situé juste après ?\n\nTes fichiers ne sont pas touchés. C'est la même opération que « Étendre le volume » dans la Gestion des disques de Windows.")) return;
                await Executer("Agrandir C:", true, new Etape("AgrandirC", null, "Agrandissement de C:"));
                await LireDisques();
            });

            Bouton("btnCpuTemp", async () =>
            {
                if (!Confirmer("Installer et lancer LibreHardwareMonitor (gratuit, open source) pour lire la température du processeur ?\n\n"
                    + "Il installe un petit pilote pour lire les capteurs. Garde-le ouvert : dans son menu Options, coche « Start Minimized », « Minimize To Tray » et « Run On Windows Startup » pour qu'il tourne discrètement.")) return;
                await Executer("Température du processeur", false, new Etape("Lhm", null, "Installation de LibreHardwareMonitor"));
            });

            Bouton("btnPrivacy", async () =>
            {
                List<string> l = new List<string>();
                string[,] cases = { { "chkTelem", "telem" }, { "chkAdId", "adid" }, { "chkTailored", "tailored" }, { "chkActivity", "activity" }, { "chkInk", "ink" },
                                    { "chkTasks", "tasks" }, { "chkWerSend", "wersend" }, { "chkAds", "ads" }, { "chkBing", "bing" }, { "chkWidgets", "widgets" },
                                    { "chkCopilot", "copilot" }, { "chkBgApps", "bgapps" } };
                for (int i = 0; i < cases.GetLength(0); i++) if (Coche(cases[i, 0])) l.Add(cases[i, 1]);
                if (l.Count == 0) return;
                await Executer("Confidentialité", true, new Etape("Confidentialite", string.Join(",", l.ToArray()), "Réglages de confidentialité"));
            });
            Bouton("btnPrivacyUndo", async () =>
            {
                if (!Confirmer("Remettre tous les réglages de confidentialité comme Windows les avait d'origine ?")) return;
                await Executer("Confidentialité", true, new Etape("ConfidentialiteRetablir", null, "Rétablissement des réglages par défaut"));
            });
            Bouton("btnVpnPays", async () =>
            {
                C<ComboBox>("cbVpnPays").Items.Clear();
                await Executer("VPN", false, new Etape("VpnPays", null, "Liste des pays VPN"));
                bool vide = C<ComboBox>("cbVpnPays").Items.Count == 0;
                C<ComboBox>("cbVpnPays").IsEnabled = !vide; C<Button>("btnVpnOn").IsEnabled = !vide;
                if (!vide && C<ComboBox>("cbVpnPays").SelectedIndex < 0) C<ComboBox>("cbVpnPays").SelectedIndex = 0;
            });
            Bouton("btnVpnOn", async () =>
            {
                ComboBoxItem it = C<ComboBox>("cbVpnPays").SelectedItem as ComboBoxItem;
                if (it == null) return;
                C<TextBlock>("txtVpnEtat").Text = T("Connexion en cours...");
                await Executer("VPN", false, new Etape("VpnActiver", (string)it.Tag + (C<CheckBox>("chkKillSwitch").IsChecked == true ? ";ks" : ""), "Activation du VPN (" + it.Content + ")"));
            });
            Bouton("btnVpnOff", async () => await Executer("VPN", false, new Etape("VpnDesactiver", null, "Désactivation du VPN")));

            // ---------------- Famille
            Bouton("btnFamilleOn", async () => await Executer("Bloqueur", false, new Etape("Filtre", "famille", "Bloqueur de publicités et sites pour adultes")));
            Bouton("btnPubOn", async () => await Executer("Bloqueur", false, new Etape("Filtre", "pub", "Bloqueur de publicités")));
            Bouton("btnFamilleOff", async () => await Executer("Bloqueur", false, new Etape("Filtre", "off", "Désactivation du bloqueur")));
            foreach (string nomCb in new string[] { "cbSemDe", "cbSemA", "cbWeDe", "cbWeA" })
                for (int hh = (nomCb.EndsWith("De") ? 5 : 8); hh <= (nomCb.EndsWith("De") ? 20 : 23); hh++) C<ComboBox>(nomCb).Items.Add(new ComboBoxItem { Content = hh + " h", Tag = hh });
            C<ComboBox>("cbSemDe").SelectedIndex = 2; C<ComboBox>("cbSemA").SelectedIndex = 12; C<ComboBox>("cbWeDe").SelectedIndex = 3; C<ComboBox>("cbWeA").SelectedIndex = 13;
            Bouton("btnComptes", async () =>
            {
                C<ComboBox>("cbCompte").Items.Clear();
                await Executer("Comptes", false, new Etape("ComptesListe", null, "Liste des comptes Windows"));
                bool vide = C<ComboBox>("cbCompte").Items.Count == 0;
                if (vide) Log("Aucun autre compte sur ce PC : crée d'abord un compte pour l'enfant (Paramètres > Comptes > Famille).");
                C<ComboBox>("cbCompte").IsEnabled = !vide; C<Button>("btnHorairesOn").IsEnabled = !vide; C<Button>("btnHorairesOff").IsEnabled = !vide;
                if (!vide) C<ComboBox>("cbCompte").SelectedIndex = 0;
            });
            Bouton("btnHorairesOn", async () =>
            {
                ComboBoxItem cpt = C<ComboBox>("cbCompte").SelectedItem as ComboBoxItem;
                if (cpt == null) return;
                int sd = (int)((ComboBoxItem)C<ComboBox>("cbSemDe").SelectedItem).Tag, sa = (int)((ComboBoxItem)C<ComboBox>("cbSemA").SelectedItem).Tag;
                int wd = (int)((ComboBoxItem)C<ComboBox>("cbWeDe").SelectedItem).Tag, wa = (int)((ComboBoxItem)C<ComboBox>("cbWeA").SelectedItem).Tag;
                if (sa <= sd || wa <= wd) { MessageBox.Show(Win, T("L'heure de fin doit être après l'heure de début."), "Optimiseur PC"); return; }
                if ("admin".Equals(cpt.ToolTip as string) && !Confirmer(T("Ce compte est administrateur : il pourrait retirer la limite lui-même. Pour un enfant, mieux vaut un compte standard.") + "\n\n" + T("Appliquer quand même ?"))) return;
                await Executer("Horaires", false, new Etape("Horaires", (string)cpt.Tag + ";" + sd + ";" + sa + ";" + wd + ";" + wa, "Horaires de " + cpt.Tag));
                C<Button>("btnComptes").RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            });
            Bouton("btnHorairesOff", async () =>
            {
                ComboBoxItem cpt = C<ComboBox>("cbCompte").SelectedItem as ComboBoxItem;
                if (cpt == null) return;
                await Executer("Horaires", false, new Etape("Horaires", (string)cpt.Tag + ";off", "Horaires de " + cpt.Tag));
                C<Button>("btnComptes").RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            });
            C<TextBox>("tbSauvDest").Text = LireReglage("SauvDest", "");
            Bouton("btnSauvChoisir", async () =>
            {
                using (System.Windows.Forms.FolderBrowserDialog dlg = new System.Windows.Forms.FolderBrowserDialog())
                {
                    dlg.Description = T("Choisis le disque ou le dossier où ranger la sauvegarde.");
                    if (dlg.ShowDialog() != System.Windows.Forms.DialogResult.OK) return;
                    if (dlg.SelectedPath.StartsWith(Environment.GetEnvironmentVariable("SystemDrive") ?? "C:", StringComparison.OrdinalIgnoreCase) &&
                        !Confirmer(T("Ce dossier est sur le même disque que Windows : si le disque tombe en panne, la sauvegarde est perdue aussi. Un disque externe est plus sûr.") + "\n\n" + T("Utiliser ce dossier quand même ?"))) return;
                    C<TextBox>("tbSauvDest").Text = dlg.SelectedPath;
                    EcrireReglage("SauvDest", dlg.SelectedPath);
                }
                if (C<CheckBox>("chkSauvAuto").IsChecked == true)
                    await Executer("Sauvegarde", false, new Etape("SauvegardeAuto", "on;" + C<TextBox>("tbSauvDest").Text, "Sauvegarde automatique"));
            });
            Bouton("btnSauvNow", async () =>
            {
                string destSauv = C<TextBox>("tbSauvDest").Text;
                if (destSauv == "") { MessageBox.Show(Win, T("Choisis d'abord où ranger la sauvegarde."), "Optimiseur PC"); return; }
                await Executer("Sauvegarde", false, new Etape("Sauvegarde", destSauv, "Sauvegarde des documents"));
            });
            CheckBox sauvAuto = C<CheckBox>("chkSauvAuto");
            sauvAuto.Click += async (o, e) =>
            {
                if (occupe) { sauvAuto.IsChecked = !sauvAuto.IsChecked; return; }
                string destSauv = C<TextBox>("tbSauvDest").Text;
                if (sauvAuto.IsChecked == true && destSauv == "") { sauvAuto.IsChecked = false; MessageBox.Show(Win, T("Choisis d'abord où ranger la sauvegarde."), "Optimiseur PC"); return; }
                await Executer("Sauvegarde", false, new Etape("SauvegardeAuto", sauvAuto.IsChecked == true ? "on;" + destSauv : "off", "Sauvegarde automatique"));
            };

            // ---------------- Entretien programmé et annulation
            CheckBox entretien = C<CheckBox>("chkEntretien");
            entretien.Click += async (o, e) =>
            {
                if (occupe) { entretien.IsChecked = !entretien.IsChecked; return; }
                await Executer("Entretien automatique", false, new Etape("Entretien", entretien.IsChecked == true ? "on" : "off", "Entretien automatique"));
            };
            CheckBox rapport = C<CheckBox>("chkRapport");
            rapport.Click += async (o, e) =>
            {
                if (occupe) { rapport.IsChecked = !rapport.IsChecked; return; }
                await Executer("Rapport", false, new Etape("Rapport", rapport.IsChecked == true ? "on" : "off", "Envoi de l'état au dépanneur"));
                if (rapport.IsChecked == true) await Analyser();
            };
            Bouton("btnAnnulerModifs", async () =>
            {
                pointInfo = null;
                await Executer("Point de restauration", false, new Etape("DernierPoint", null, "Recherche du dernier point de restauration"));
                if (pointInfo == null || pointInfo[1] == "0") { MessageBox.Show(Win, T("Aucun point de restauration sur ce PC."), "Optimiseur PC"); return; }
                if (!Confirmer(T("Remettre le PC dans l'état du") + " " + pointInfo[2] + " (" + pointInfo[3] + ") ?\n\n" +
                    T("Les réglages et programmes modifiés depuis seront annulés. Tes documents, photos et fichiers ne sont pas touchés.") + "\n" +
                    T("Le PC va redémarrer tout de suite : enregistre ton travail. Ça peut prendre 10 à 20 minutes.")))
                    return;
                await Executer("Annulation", false, new Etape("AnnulerModifs", pointInfo[1], "Retour au point de restauration"));
            });
            Bouton("btnBloatScan", async () =>
            {
                C<StackPanel>("spBloat").Children.Clear();
                await Executer("Applications préinstallées", false, new Etape("BloatListe", null, "Recherche des applications préinstallées"));
                if (C<StackPanel>("spBloat").Children.Count == 0) AjouterTexte(C<StackPanel>("spBloat"), "Aucune application inutile connue trouvée.");
            });
            Bouton("btnBloatRemove", async () =>
            {
                List<string> noms = new List<string>();
                List<string> libelles = new List<string>();
                foreach (UIElement e in C<StackPanel>("spBloat").Children)
                {
                    CheckBox cb = e as CheckBox;
                    if (cb != null && cb.IsChecked == true) { noms.Add((string)cb.Tag); libelles.Add("• " + cb.Uid); }
                }
                if (noms.Count == 0) { MessageBox.Show(Win, "Coche d'abord les applications à supprimer.", "Optimiseur PC"); return; }
                if (!Confirmer("Supprimer ces applications ?\n\n" + string.Join("\n", libelles.ToArray()) + "\n\nElles peuvent être réinstallées depuis le Microsoft Store.")) return;
                await Executer("Applications préinstallées", true, new Etape("BloatSupprimer", string.Join(",", noms.ToArray()), "Suppression des applications"));
                C<StackPanel>("spBloat").Children.Clear();
                await Executer("Applications préinstallées", false, new Etape("BloatListe", null, "Nouvelle recherche"));
            });

            // ---- v1.3 : dépannage
            Bouton("btnQuickAssist", async () =>
            {
                try { Process.Start(new ProcessStartInfo("quickassist.exe") { UseShellExecute = true }); Log("Assistance rapide ouverte."); }
                catch
                {
                    Log("Assistance rapide n'est pas installée : ouverture du Microsoft Store pour l'installer (gratuit).");
                    Ouvrir("ms-windows-store://pdp/?ProductId=9P7BP5VNWKX5");
                }
                await Task.FromResult(0);
            });
            Bouton("btnFixSound", async () => await Executer("Son", true, new Etape("Son", null, "Réparation du son")));
            Bouton("btnFixNet", async () =>
            {
                if (!Confirmer("Réinitialiser les réglages réseau de Windows ?\n\nLa connexion peut couper quelques secondes, et il faudra redémarrer le PC après. Les connexions VPN ou les réglages réseau manuels (adresse IP fixe) peuvent être à refaire.")) return;
                await Executer("Réseau", true, new Etape("Reseau", null, "Réparation du réseau"));
            });
            Bouton("btnDevScan", async () =>
            {
                C<StackPanel>("spDevs").Children.Clear();
                await Executer("Périphériques", false, new Etape("PeriphErreurs", null, "Recherche des périphériques en erreur"));
            });
            Bouton("btnFixRes", async () => await Executer("Affichage", false, new Etape("Resolution", null, "Vérification de l'affichage")));
            Bouton("btnDisplay", async () => { Ouvrir("ms-settings:display"); await Task.FromResult(0); });
            Bouton("btnGhostScan", async () =>
            {
                nbFantomes = 0; fantomesParClasse.Clear();
                C<TextBlock>("txtGhost").Text = "";
                await Executer("Anciens périphériques", false, new Etape("Fantomes", null, "Recherche des anciens périphériques"));
            });
            Bouton("btnGhostRemove", async () =>
            {
                if (!Confirmer("Supprimer les " + nbFantomes + " anciens périphériques non branchés de la liste de Windows ?\n\nS'ils sont rebranchés, Windows les réinstalle tout seul.")) return;
                await Executer("Anciens périphériques", true, new Etape("FantomesSupprimer", null, "Nettoyage des anciens périphériques"));
                nbFantomes = 0; fantomesParClasse.Clear();
                await Executer("Anciens périphériques", false, new Etape("Fantomes", null, "Nouvelle recherche"));
            });
            // ---- v1.3 : jeux
            Bouton("btnGameOn", async () => await Executer("Mode Jeu", false, new Etape("ModeJeu", "on", "Activation du mode Jeu")));
            Bouton("btnGameOff", async () => await Executer("Mode Jeu", false, new Etape("ModeJeu", "off", "Désactivation du mode Jeu")));
            Bouton("btnComponents", async () =>
            {
                if (!Confirmer("Installer ou mettre à jour les composants de jeu de Microsoft (Visual C++, DirectX, .NET, XNA) ?\n\nQuelques minutes.")) return;
                await Executer("Composants de jeu", false, new Etape("Composants", null, "Composants de jeu"));
            });
            // ---- v1.3 : fiche système
            Bouton("btnSysInfo", async () =>
            {
                C<StackPanel>("spSys").Children.Clear(); fiche.Clear(); grilleSys = null;
                await Executer("Fiche système", false, new Etape("FicheSysteme", null, "Lecture des informations"));
            });
            Bouton("btnSysCopy", async () =>
            {
                try { Clipboard.SetText("Fiche système — Optimiseur PC (Cédric Boboch)\r\n" + fiche.ToString()); Statut("Fiche copiée dans le presse-papiers."); }
                catch (Exception ex) { Log("Copie impossible : " + ex.Message); }
                await Task.FromResult(0);
            });
            // ---- v1.3 : pilotes
            Bouton("btnDrvList", async () =>
            {
                C<StackPanel>("spDrvList").Children.Clear();
                await Executer("Pilotes", false, new Etape("PilotesListe", null, "Liste des pilotes"));
            });
            Bouton("btnDrvBackup", async () =>
            {
                string d = ChoisirDossier("Choisis où sauvegarder les pilotes (une clé USB, c'est l'idéal) :");
                if (d == null) return;
                await Executer("Sauvegarde des pilotes", false, new Etape("PilotesSauver", d.TrimEnd('\\'), "Sauvegarde des pilotes"));
            });
            Bouton("btnDrvRestore", async () =>
            {
                string d = ChoisirDossier("Choisis le dossier de sauvegarde des pilotes (« Pilotes_NOMDUPC_date ») :");
                if (d == null) return;
                if (!Confirmer("Installer les pilotes contenus dans :\n" + d + " ?\n\nUn point de restauration est créé avant.")) return;
                await Executer("Restauration des pilotes", true, new Etape("PilotesRestaurer", d.TrimEnd('\\'), "Restauration des pilotes"));
            });
            Bouton("btnCatalogHome", async () => { Ouvrir("https://www.catalog.update.microsoft.com/"); await Task.FromResult(0); });
            Bouton("btnTld", async () => { if (!LancerOutil("mesdrivers")) Ouvrir("https://www.touslesdrivers.com/index.php?v_page=29"); await Task.FromResult(0); });
            Bouton("btnSdio", async () => { Ouvrir("https://www.glenn.delahoy.com/snappy-driver-installer-origin/"); await Task.FromResult(0); });

            // ---- v1.4 : boîte à outils
            Bouton("btnToolsUpdate", async () =>
            {
                await Executer("Boîte à outils", false, new Etape("OutilsTelecharger", dossier + "\\Outils", "Mise à jour des outils depuis GitHub"));
                await ListerOutils();
            });
            Bouton("btnToolsLicences", async () =>
            {
                string f = Path.Combine(dossier, "Outils", "LICENCES.txt");
                if (File.Exists(f)) Process.Start(new ProcessStartInfo("notepad.exe", "\"" + f + "\"") { UseShellExecute = true });
                else MessageBox.Show(Win, "Aucun outil installé pour l'instant.", "Optimiseur PC");
                await Task.FromResult(0);
            });

            // ---- v1.5 : aide, antivirus, clé de secours, SDIO
            Bouton("btnHelpMe", async () => await DemanderAide(true));
            Bouton("btnAvMaj", async () => { await Executer("Antivirus", false, new Etape("DefenderMaj", null, "Mise à jour de Defender")); await EtatAntivirus(); });
            Bouton("btnAvQuick", async () => await AnalyseDefender("quick", "Analyse rapide"));
            Bouton("btnAvFull", async () =>
            {
                if (!Confirmer("L'analyse complète peut durer plus d'une heure. Tu peux continuer à utiliser le PC pendant ce temps.\n\nLancer ?")) return;
                await AnalyseDefender("full", "Analyse complète");
            });
            Bouton("btnAvFolder", async () =>
            {
                string d = ChoisirDossier("Choisis le dossier ou la clé USB à analyser avec Microsoft Defender :");
                if (d != null) await AnalyseDefender(d, "Analyse de " + d);
            });
            Bouton("btnAvClean", async () =>
            {
                if (!Confirmer("Supprimer ou mettre en quarantaine les menaces actives trouvées par Defender ?")) return;
                await Executer("Antivirus", false, new Etape("DefenderNettoyer", null, "Nettoyage des menaces"));
                await AnalyseDefender(null, null);
            });
            Bouton("btnClamScan", async () =>
            {
                string d = ChoisirDossier("Choisis le dossier ou la clé USB à analyser avec ClamAV :");
                if (d == null) return;
                C<StackPanel>("spClam").Children.Clear(); C<TextBlock>("txtClam").Text = "";
                await Executer("ClamAV", false, new Etape("ClamScan", d.TrimEnd('\\'), "Analyse ClamAV"));
            });
            Bouton("btnClamMaj", async () => await Executer("ClamAV", false, new Etape("ClamMaj", null, "Mise à jour de ClamAV")));
            Bouton("btnKeyAv", async () => await FaireCle("av"));
            Bouton("btnAvRenforcer", async () => { await Executer("Antivirus", false, new Etape("ProtectionActiver", null, "Protection maximale de Defender")); await EtatAntivirus(); });
            Bouton("btnAvRemplacer", async () =>
            {
                if (MessageBox.Show(Win, "Désinstaller " + avAutre + " et passer à Microsoft Defender ?\n\nSi une fenêtre de désinstallation s'ouvre, valide-la jusqu'au bout.\nIl faudra ensuite redémarrer le PC.", "Antivirus", MessageBoxButton.YesNo, MessageBoxImage.Question) != MessageBoxResult.Yes) return;
                await Executer("Antivirus", true, new Etape("AutreAvRetirer", null, "Désinstallation de l'ancien antivirus"));
                EcrireReglage("ProtegerApresRedemarrage", "1");
                if (MessageBox.Show(Win, "Redémarrer le PC maintenant pour terminer ?\n\nAprès le redémarrage, l'Optimiseur règlera Defender en protection maximale tout seul.", "Antivirus", MessageBoxButton.YesNo, MessageBoxImage.Question) == MessageBoxResult.Yes)
                    Process.Start(new ProcessStartInfo("shutdown.exe", "/r /t 5") { CreateNoWindow = true, UseShellExecute = false });
                await EtatAntivirus();
            });
            Bouton("btnKeyClone", async () => await FaireCle("clone"));
            C<ComboBox>("cbUsb").SelectionChanged += (o, e) => MajBoutonsCle();
            Bouton("btnMajNow", async () => await AssistantMaj(true, true));
            C<CheckBox>("chkMajAuto").Click += (o, e) => { EcrireReglage("MajAuto", C<CheckBox>("chkMajAuto").IsChecked == true ? "1" : "0"); };
            Bouton("btnRdAide", async () => await DemanderAide(false));
            Bouton("btnRdRepare", async () =>
            {
                C<Border>("bdRdAide").Visibility = Visibility.Collapsed;
                C<Border>("bdRdRepare").Visibility = Visibility.Visible;
                C<TextBox>("tbRdId").Focus();
                await Task.FromResult(0);
            });
            Bouton("btnRdConnect", async () =>
            {
                string id = C<TextBox>("tbRdId").Text.Replace(" ", "").Trim(), pw = C<TextBox>("tbRdPw").Text.Trim();
                if (id.Length < 6) { MessageBox.Show(Win, "Tape l'identifiant que ton ami lit sur son écran (9 ou 10 chiffres).", "Aide à distance"); return; }
                await Executer("Aide à distance", false, new Etape("AideConnecter", id + "|" + pw, "Connexion au PC de ton ami"));
            });
            C<Button>("btnRdStop").Click += async (o, e) =>
            {
                // toujours disponible, même pendant une autre opération : couper l'accès ne doit jamais attendre
                Log("▶ Fin de l'aide à distance");
                try { await Lancer("AideArreter", null); } catch (Exception ex) { Log("Erreur : " + ex.Message); }
                C<Border>("bdRdAide").Visibility = Visibility.Collapsed;
            };
            Bouton("btnSdioRun", async () => await Executer("Pilotes manquants", false, new Etape("PilotesSdio", null, "Installation automatique des pilotes manquants")));

            CheckBox auto = C<CheckBox>("chkAutoStart");
            auto.Click += async (o, e) =>
            {
                if (occupe) { auto.IsChecked = !auto.IsChecked; return; }
                await Executer("Démarrage automatique", false, new Etape("AutoDemarrage", auto.IsChecked == true ? "on" : "off", auto.IsChecked == true ? "Activation du démarrage avec Windows" : "Désactivation du démarrage avec Windows"));
            };

            Bouton("btnDrvScan", async () =>
            {
                C<StackPanel>("spDrivers").Children.Clear(); C<StackPanel>("spDrivers").Tag = null;
                C<Button>("btnDrvInstall").IsEnabled = false;
                await Executer("Pilotes", false, new Etape("PilotesRecherche", null, "Recherche des pilotes"));
            });
            Bouton("btnDrvInstall", async () =>
            {
                if (!Confirmer("Installer les pilotes trouvés sur Windows Update ?\nUn point de restauration est créé avant.")) return;
                await Executer("Installation des pilotes", true, new Etape("PilotesInstaller", null, "Pilotes Windows Update"), new Etape("PilotesFabricant", null, "Outil du fabricant"), new Etape("PilotesSdio", null, "Pilotes manquants (SDIO, automatique)"));
            });
            Bouton("btnGpuTool", async () => { Ouvrir(gpuCible); await Task.FromResult(0); });
            Bouton("btnVendor", async () =>
            {
                if (vendorId != "")
                {
                    await Executer("Outil du fabricant", false, new Etape("Winget", vendorId, "Installation de l'outil du fabricant"));
                }
                else Ouvrir(vendorUrl);
            });
            Bouton("btnIntel", async () => await Executer("Intel", false, new Etape("Winget", "Intel.IntelDriverAndSupportAssistant", "Intel Driver & Support Assistant")));
            Bouton("btnAppsList", async () => await Executer("Logiciels", false, new Etape("LogicielsListe", null, "Liste des mises à jour")));
            Bouton("btnAppsUpdate", async () =>
            {
                if (!Confirmer("Mettre à jour tous les logiciels qui ont une mise à jour (winget) ?\nFerme tes programmes ouverts avant.")) return;
                await Executer("Mise à jour des logiciels", false, new Etape("LogicielsMaj", null, "Mise à jour des logiciels"));
            });

            CheckBox h1 = C<CheckBox>("chkHiber"), h2 = C<CheckBox>("chkHiberOff");
            h1.Checked += (o, e) => h2.IsChecked = false;
            h2.Checked += (o, e) => h1.IsChecked = false;
            Bouton("btnPerf", async () =>
            {
                List<Etape> l = new List<Etape>();
                if (Coche("chkPower")) l.Add(new Etape("PlanAlim", null, "Plan d'alimentation"));
                if (Coche("chkHiber")) l.Add(new Etape("Hibernation", "reduced", "Hibernation"));
                if (Coche("chkHiberOff")) l.Add(new Etape("Hibernation", "off", "Hibernation"));
                if (Coche("chkDvr")) l.Add(new Etape("GameDVR", null, "Game DVR"));
                if (Coche("chkOptim")) l.Add(new Etape("Optimiser", null, "Optimisation du disque"));
                if (l.Count > 0) await Executer("Performances", true, l.ToArray());
            });

            Bouton("btnRepair", async () =>
            {
                if (!Confirmer("Lancer DISM puis SFC ? Compter 15 à 40 minutes. Tu peux continuer à utiliser le PC pendant ce temps.")) return;
                await Executer("Réparation", false, new Etape("Reparation", null, "Vérification et réparation de Windows"));
            });

            Bouton("btnSettings", async () =>
            {
                List<Etape> l = new List<Etape>();
                if (Coche("chkSense")) l.Add(new Etape("AssistantStockage", null, "Assistant Stockage"));
                if (Coche("chkDO")) l.Add(new Etape("LimiteDO", null, "Cache Delivery Optimization"));
                if (Coche("chkWER")) l.Add(new Etape("LimiteWER", null, "Rapports d'erreurs"));
                if (l.Count > 0) await Executer("Réglages durables", true, l.ToArray());
            });
            Bouton("btnRestore", async () =>
            {
                Microsoft.Win32.OpenFileDialog d = new Microsoft.Win32.OpenFileDialog();
                d.InitialDirectory = Path.Combine(dossier, "Sauvegardes");
                d.Filter = "Sauvegardes du registre|*.reg;*.absente.txt";
                if (d.ShowDialog(Win) != true) return;
                if (!Confirmer("Restaurer cette sauvegarde ?\n" + Path.GetFileName(d.FileName))) return;
                await Executer("Restauration", false, new Etape("Restaurer", d.FileName, "Restauration du registre"));
            });
            Bouton("btnBackups", async () => { Process.Start("explorer.exe", "\"" + Path.Combine(dossier, "Sauvegardes") + "\""); await Task.FromResult(0); });
        }

        void Bouton(string nom, Func<Task> action)
        {
            Button b = C<Button>(nom);
            if (b == null) return;
            boutons.Add(b);
            b.Click += async (o, e) => { if (!occupe) await action(); };
        }

        bool Coche(string nom) { CheckBox c = C<CheckBox>(nom); return c != null && c.IsChecked == true; }

        bool Confirmer(string texte)
        {
            return MessageBox.Show(Win, texte, "Optimiseur PC", MessageBoxButton.YesNo, MessageBoxImage.Question) == MessageBoxResult.Yes;
        }

        void Ouvrir(string cible)
        {
            if (string.IsNullOrEmpty(cible)) return;
            try { Process.Start(new ProcessStartInfo(cible) { UseShellExecute = true }); }
            catch (Exception ex) { Log("Impossible d'ouvrir " + cible + " : " + ex.Message); }
        }

        // ------------------------------------------------------------ exécution
        async Task Executer(string titre, bool modifie, params Etape[] etapes)
        {
            // Une tâche est déjà en cours (démarrage, vérification automatique…) : on attend son tour au lieu de l'ignorer
            for (int attente = 0; occupe && attente < 2400; attente++) await Task.Delay(250);
            if (occupe) return;
            Occupe(true, titre + "...");
            try
            {
                if (modifie && !pointFait)
                {
                    Statut("Création d'un point de restauration...");
                    await Lancer("PointRestauration", null);
                    pointFait = true;
                }
                int i = 0;
                foreach (Etape e in etapes)
                {
                    i++;
                    Statut(etapes.Length > 1 ? (titre + " — étape " + i + "/" + etapes.Length + " : " + e.Libelle) : (e.Libelle + "..."));
                    Log("");
                    Log("▶ " + e.Libelle);
                    await Lancer(e.Action, e.Arg);
                }
                Statut(titre + " : terminé.");
            }
            catch (Exception ex) { Log("Erreur : " + ex.Message); Statut("Erreur."); }
            finally { Occupe(false, null); }
        }

        Task<int> Lancer(string action, string arg)
        {
            string args = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + moteur + "\" -Action " + action +
                          " -Dossier \"" + dossier + "\"";
            if (!string.IsNullOrEmpty(arg))
            {
                string a = arg.Replace("\"", "'");
                a += new string('\\', a.Length - a.TrimEnd('\\').Length);   // « E:\ » : on double les \ finaux, sinon \" échappe le guillemet
                args += " -Arg \"" + a + "\"";
            }
            ProcessStartInfo psi = new ProcessStartInfo("powershell.exe", args);
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            Encoding oem = Encoding.GetEncoding(CultureInfo.CurrentCulture.TextInfo.OEMCodePage);
            psi.StandardOutputEncoding = oem;
            psi.StandardErrorEncoding = oem;
            Process p = new Process();
            p.StartInfo = psi;
            p.OutputDataReceived += (s, e) => { if (e.Data != null) Win.Dispatcher.BeginInvoke(new Action(() => Ligne(e.Data))); };
            p.ErrorDataReceived += (s, e) => { if (!string.IsNullOrWhiteSpace(e.Data)) Win.Dispatcher.BeginInvoke(new Action(() => Log("  [!] " + e.Data))); };
            return Task.Run(() =>
            {
                p.Start();
                p.BeginOutputReadLine();
                p.BeginErrorReadLine();
                p.WaitForExit();
                int c = p.ExitCode;
                p.Dispose();
                return c;
            });
        }

        void Occupe(bool oui, string statut)
        {
            occupe = oui;
            HeroOccupe(oui);
            ProgressBar pb = C<ProgressBar>("pbBusy");
            pb.IsIndeterminate = oui;
            foreach (Button b in boutons) b.IsEnabled = !oui;
            if (!oui)
            {
                C<Button>("btnDrvInstall").IsEnabled = C<StackPanel>("spDrivers").Children.Count > 0 && !"vide".Equals(C<StackPanel>("spDrivers").Tag);
                C<Button>("btnGpuTool").IsEnabled = gpuCible != "";
                C<Button>("btnVendor").IsEnabled = vendorUrl != "" || vendorId != "";
                C<Button>("btnExtendC").IsEnabled = cGain > 1073741824;
                bool aBloat = false;
                foreach (UIElement e in C<StackPanel>("spBloat").Children) if (e is CheckBox) aBloat = true;
                C<Button>("btnBloatRemove").IsEnabled = aBloat;
                C<Button>("btnGhostRemove").IsEnabled = nbFantomes > 0;
                C<Button>("btnSysCopy").IsEnabled = fiche.Length > 0;
                C<Button>("btnAvClean").IsEnabled = menacesActives > 0;
                MajBoutonsCle();
                if (majEnAttente != null)
                {
                    string[] m = majEnAttente; majEnAttente = null;
                    Win.Dispatcher.BeginInvoke(new Action(() => AppliquerMaj(m[0], m[1], m.Length > 2 ? m[2] : "")), DispatcherPriority.Background);
                }
            }
            if (statut != null) Statut(statut);
        }

        void Statut(string t) { C<TextBlock>("txtStatus").Text = t; }

        void Log(string t)
        {
            TextBox tb = C<TextBox>("txtLog");
            tb.AppendText(t + "\n");
            tb.ScrollToEnd();
            try { File.AppendAllText(journal, t + Environment.NewLine, Encoding.UTF8); } catch { }
        }

        // ------------------------------------------------- lignes de données
        static string Taille(double o)
        {
            if (o >= 1073741824) return (o / 1073741824).ToString("N2") + " Go";
            if (o >= 1048576) return (o / 1048576).ToString("N0") + " Mo";
            return (o / 1024).ToString("N0") + " Ko";
        }

        static double Nb(string s)
        {
            double d; double.TryParse(s, NumberStyles.Any, CultureInfo.InvariantCulture, out d); return d;
        }

        void Ligne(string l)
        {
            if (!l.StartsWith("##")) { Log(l); return; }
            string[] p = l.Substring(2).Split('|');
            string type = p[0];
            try
            {
                switch (type)
                {
                    case "STAT": Stat(p); break;
                    case "SPACE":
                        if (p[1] == "Ce qui prend de la place") break;
                        AjouterLigneTaille(C<StackPanel>("spSpace"), p[1], Nb(p[2]), p[1] == "Analyse");
                        break;
                    case "BIG": AjouterLigneTaille(C<StackPanel>("spBig"), p[1], Nb(p[2]), false); break;
                    case "SU": AjouterDemarrage(p[1], p[2] == "1", p[3], p.Length > 4 ? p[4] : ""); break;
                    case "DRV": AjouterTexte(C<StackPanel>("spDrivers"), "• " + p[1]); break;
                    case "DRVCOUNT":
                        if (p[1] == "0") { AjouterTexte(C<StackPanel>("spDrivers"), "Aucun nouveau pilote proposé : tout est à jour côté Windows Update."); C<StackPanel>("spDrivers").Tag = "vide"; }
                        break;
                    case "GPU":
                        gpuCible = p[2];
                        C<TextBlock>("txtGpuTool").Text = (p[1] == "AMD"
                            ? "Carte AMD détectée : les pilotes les plus récents viennent d'AMD Software Adrenalin (bouton « Rechercher des mises à jour »)."
                            : "Carte NVIDIA détectée : les pilotes les plus récents viennent de l'application NVIDIA (onglet « Pilotes »).")
                            + (p[2].StartsWith("http") ? " L'outil n'est pas installé : le bouton ouvre la page officielle." : "");
                        C<Button>("btnGpuTool").Content = p[2].StartsWith("http") ? "Télécharger l'outil " + p[1] : "Ouvrir l'outil " + p[1];
                        break;
                    case "VENDOR":
                        vendorId = p[2]; vendorUrl = p[3];
                        C<TextBlock>("txtVendor").Text = "Outil officiel du fabricant : " + p[1] + (vendorId != "" ? " (installé automatiquement, sans fenêtre)." : " (ouverture de la page officielle).");
                        C<Button>("btnVendor").Content = "Installer / ouvrir " + p[1];
                        break;
                    case "INTEL": C<Button>("btnIntel").Visibility = Visibility.Visible; break;
                    case "WINGETFAIL": if (vendorUrl != "" && vendorUrl.StartsWith("http")) { Log("Ouverture de la page officielle à la place."); Ouvrir(vendorUrl); } break;
                    case "FREE":
                        double v = Nb(p[1]);
                        if (phaseLibre == 1) { libreAvant = v; phaseLibre = 2; }
                        else if (phaseLibre == 2)
                        {
                            double gain = Math.Max(0, v - libreAvant);
                            string t = "Espace libéré : " + Taille(gain) + "  —  libre maintenant : " + Taille(v);
                            if (cibleResultatLibre != null) cibleResultatLibre.Text = t;
                            Log(t); phaseLibre = 0;
                        }
                        break;
                    case "ADW": AjouterAdware(p); break;
                    case "DISK": AjouterDisque(p); break;
                    case "AUTO": C<CheckBox>("chkAutoStart").IsChecked = p[1] == "on"; break;
                    case "AV": EtatAv(p); break;
                    case "AVAUTRE": avAutre = p[1]; break;
                    case "MENACE": AjouterMenace(p); break;
                    case "MENACECOUNT": if (p[1] == "0") AjouterTexte(C<StackPanel>("spThreats"), "Aucune menace détectée récemment."); break;
                    case "CLAMPUA":
                        Border bpu = Carte("#FFB040");
                        bpu.Child = new TextBlock { Text = p[2].Replace("PUA.", "") + "\n" + p[1], TextWrapping = TextWrapping.Wrap, Foreground = Brush("White") };
                        C<StackPanel>("spAdwClam").Children.Add(bpu); Apparaitre(bpu);
                        break;
                    case "CLAMPUACOUNT":
                        TextBlock tpu = C<TextBlock>("txtAdwClam");
                        tpu.Text = p[1] == "-1" ? "Analyse impossible : voir le journal." : p[1] == "0" ? "Aucun adware ni programme indésirable trouvé." : p[1] + " élément(s) indésirable(s) : désinstalle le programme concerné avec Bulk Crap Uninstaller (Boîte à outils).";
                        tpu.Foreground = p[1] == "0" ? Brush("#2FB574") : Brush("#FFB040");
                        break;
                    case "CLAM":
                        Border bcl = Carte("#FF5A5A");
                        bcl.Child = new TextBlock { Text = p[2] + "\n" + p[1], TextWrapping = TextWrapping.Wrap, Foreground = Brush("White") };
                        C<StackPanel>("spClam").Children.Add(bcl); Apparaitre(bcl);
                        break;
                    case "CLAMCOUNT":
                        TextBlock tc = C<TextBlock>("txtClam");
                        tc.Text = p[1] == "0" ? "ClamAV n'a rien trouvé." : p[1] + " fichier(s) suspect(s) : fais-les vérifier par Defender ou VirusTotal (page Secours) avant de les supprimer.";
                        tc.Foreground = p[1] == "0" ? Brush("#2FB574") : Brush("#FFB040");
                        break;
                    case "PCT":
                        ProgressBar pk = C<ProgressBar>("pbKey"); pk.Visibility = Visibility.Visible; pk.Value = Nb(p[1]);
                        if (p.Length > 2) C<TextBlock>("txtKeyEtape").Text = p[2];
                        break;
                    case "CLEFIN": FinCle(p[1] == "1", p.Length > 2 ? p[2] : ""); break;
                    case "MAJ": ResultatMaj(p); break;
                    case "LIMITES": LimitesPartition(p); break;
                    case "DISKPROG": ProgresTache(p); break;
                    case "DISKMSG":
                        if (p.Length > 3)
                            MessageBox.Show(Win, p[3].Replace("\\n", "\n"), p[2], MessageBoxButton.OK, p[1] == "ok" ? MessageBoxImage.Information : p[1] == "warn" ? MessageBoxImage.Warning : MessageBoxImage.Error);
                        break;
                    case "AIDE": ResultatAide(p); break;
                    case "VPNPAYS":
                        C<ComboBox>("cbVpnPays").Items.Add(new ComboBoxItem { Content = p[2] + " (" + p[3] + " " + T("serveurs") + (p.Length > 4 && p[4] != "0" ? ", " + p[4] + " Mbit/s" : "") + ")", Tag = p[1] });
                        break;
                    case "VPN":
                        if (p[1] == "on") C<TextBlock>("txtVpnEtat").Text = T("VPN ACTIF : sortie Internet par") + (p.Length > 3 ? " " + p[3] : "") + (p.Length > 5 && p[5] != "" ? " — " + T("adresse visible") + " : " + p[5] : "") + (p.Length > 6 && p[6] != "" ? " — " + T("chiffrement") + " " + p[6] : "") + ".";
                        else if (p[1] == "off") C<TextBlock>("txtVpnEtat").Text = T("VPN désactivé : connexion Internet normale.");
                        else if (p[1] == "coupe") C<TextBlock>("txtVpnEtat").Text = T("Le VPN est tombé : Internet est coupé pour protéger ton adresse. Clique sur Activer pour te reconnecter, ou sur Désactiver pour revenir à la connexion normale.");
                        else C<TextBlock>("txtVpnEtat").Text = T("Échec") + " : " + (p.Length > 2 ? p[2] : T("connexion impossible")) + ".";
                        break;
                    case "FILTRE":
                        C<TextBlock>("txtFamilleEtat").Text = p[1] == "famille" ? T("ACTIF : publicités, traqueurs, sites dangereux et sites pour adultes bloqués.")
                            : p[1] == "pub" ? T("ACTIF : publicités, traqueurs et sites dangereux bloqués.") : T("Bloqueur désactivé.");
                        C<TextBlock>("txtFamilleEtat").Foreground = p[1] == "off" ? Brush("#9A9AB0") : Brush("#2FB574");
                        break;
                    case "CLAMETAT":
                        C<TextBlock>("txtClamEtat").Text = p[1] == "absent" ? T("ClamAV n'est pas installé sur ce PC.")
                            : (p[1] == "ok" ? T("ClamAV : installé, signatures du") + " " + p[2] : T("ClamAV : installé, signatures à télécharger (bouton « Mettre à jour ClamAV »)."))
                              + (p.Length > 3 && p[3] == "clamav" ? " — " + T("surveille les clés USB et les téléchargements en permanence.") : p.Length > 3 && p[3] == "defender" ? " — " + T("clés USB analysées automatiquement par Defender (ClamAV en mémoire ralentirait ce PC).") : "");
                        C<TextBlock>("txtClamEtat").Foreground = p[1] == "ok" ? Brush("#2FB574") : Brush("#FFB040");
                        break;
                    case "SURV": case "CONFIGAUTO": break;
                    case "COMPTE":
                        C<ComboBox>("cbCompte").Items.Add(new ComboBoxItem { Content = p[1] + (p[2] == "admin" ? " (" + T("administrateur") + ")" : "") + (p.Length > 3 && p[3] != "" ? " — " + p[3] : ""), Tag = p[1], ToolTip = p[2] });
                        break;
                    case "SAUV":
                        if (p[1] == "ok") C<TextBlock>("txtSauvEtat").Text = T("Dernière sauvegarde :") + " " + p[2];
                        else C<TextBlock>("txtSauvEtat").Text = T("Sauvegarde impossible : disque ou dossier introuvable.");
                        break;
                    case "SAUVAUTO": C<CheckBox>("chkSauvAuto").IsChecked = p[1] == "on"; break;
                    case "RAPPORT": C<CheckBox>("chkRapport").IsChecked = p[1] == "on"; break;
                    case "ENTRETIEN": C<CheckBox>("chkEntretien").IsChecked = p[1] == "on"; break;
                    case "POINT": pointInfo = p; break;
                    case "SANTE": AjouterSante(p[1], p[2], p.Length > 3 ? p[3] : ""); break;
                    case "SANTENOTE":
                        {
                            int noteS; int.TryParse(p[1], out noteS); derniereNote = noteS;
                            TextBlock tn = C<TextBlock>("txtSanteNote");
                            tn.Text = noteS + " / 100";
                            tn.Foreground = Brush(noteS >= 80 ? "#2FB574" : noteS >= 55 ? "#FFB040" : "#FF5A5A");
                        }
                        break;
                    case "PROTECTION": EtatProtection(p[1], p[2], p.Length > 3 ? p[3] : ""); break;
                    case "QUARCOUNT":
                        {
                            int nq; int.TryParse(p[1], out nq);
                            if (nq > quarConnue && quarConnue >= 0) Bulle(T("Fichier dangereux bloqué"), T("L'antivirus a mis un fichier dangereux en quarantaine. Ouvre l'Optimiseur pour le voir."));
                            quarConnue = nq;
                            C<Button>("btnProtQuar").Visibility = nq > 0 ? Visibility.Visible : Visibility.Collapsed;
                            C<Button>("btnProtQuar").Content = T("Voir la quarantaine") + " (" + nq + ")";
                        }
                        break;
                    case "QUAR": AjouterQuarantaine(p); break;
                    case "OUTIL": AjouterOutil(p); break;
                    case "OUTILCOUNT": if (p[1] == "0") AjouterTexte(C<StackPanel>("spTools"), "Aucun outil intégré : connecte le PC à Internet et clique sur « Mettre à jour depuis GitHub »."); break;
                    case "DEV": AjouterPeripherique(p); break;
                    case "DEVCOUNT": if (p[1] == "0") AjouterTexte(C<StackPanel>("spDevs"), "Aucun périphérique en erreur : tout ton matériel fonctionne."); break;
                    case "GHOST":
                        nbFantomes++;
                        int nc; fantomesParClasse.TryGetValue(p[3], out nc); fantomesParClasse[p[3]] = nc + 1;
                        break;
                    case "GHOSTCOUNT":
                        List<string> parts = new List<string>();
                        foreach (KeyValuePair<string, int> kv in fantomesParClasse) parts.Add(kv.Value + " " + (kv.Key == "" ? "autres" : kv.Key));
                        C<TextBlock>("txtGhost").Text = nbFantomes == 0 ? "Aucun ancien périphérique : la liste est propre."
                            : nbFantomes + " ancien(s) périphérique(s) non branché(s) : " + string.Join(", ", parts.ToArray());
                        break;
                    case "RES":
                        if (p[1] == "basic") MessageBox.Show(Win, "Ton écran utilise le pilote de secours de Windows : c'est pour ça que l'image est floue ou la résolution bloquée.\n\nVa dans « Pilotes et logiciels » pour installer le pilote de ta carte graphique.", "Optimiseur PC", MessageBoxButton.OK, MessageBoxImage.Warning);
                        break;
                    case "DRVI": AjouterPilote(p); break;
                    case "JEU": EtatJeu(p[1] == "on"); break;
                    case "SYSG": AjouterGroupeSys(p[1]); break;
                    case "SYS": AjouterLigneSys(p[1], p[2]); break;
                    case "BLOAT":
                        CheckBox bc = new CheckBox { Tag = p[1], Uid = p[2], ToolTip = p[3] + "\n(nom technique : " + p[1] + ")" };
                        StackPanel bt = new StackPanel();
                        bt.Children.Add(new TextBlock { Text = p[2] });
                        bt.Children.Add(new TextBlock { Text = p[3], FontSize = 12.5, Foreground = Brush("#9A9AB0"), TextWrapping = TextWrapping.Wrap });
                        bc.Content = bt;
                        C<StackPanel>("spBloat").Children.Add(bc);
                        break;
                    case "PART": AjouterPartition(p); break;
                    case "CEXT":
                        double g = Nb(p[1]);
                        cGain = g;
                        C<TextBlock>("txtCExt").Text = g > 1073741824
                            ? "Il y a " + Taille(g) + " d'espace non utilisé juste après C: : tu peux agrandir C: sans risque."
                            : "C: utilise déjà toute la place disponible : rien à agrandir.";
                        break;
                    case "CBLOCK":
                        cGain = 0;
                        C<TextBlock>("txtCExt").Text = "Il y a " + Taille(Nb(p[1])) + " libres sur le disque, mais une partition (" + p[2] + ", souvent la partition de récupération) est placée entre C: et l'espace libre : Windows ne peut pas agrandir C: directement. "
                            + "Solution : refaire le clonage avec Hasleo Disk Clone en cochant l'option qui ajuste la taille des partitions, ou demander de l'aide avant de toucher aux partitions.";
                        break;
                    case "ADWCOUNT":
                        TextBlock ta = C<TextBlock>("txtAdw");
                        if (p[1] == "0") { ta.Text = "Rien de suspect trouvé."; ta.Foreground = new SolidColorBrush(Color.FromRgb(0x2F, 0xB5, 0x74)); }
                        else { ta.Text = p[1] + " élément(s) à vérifier"; ta.Foreground = new SolidColorBrush(Color.FromRgb(0xFF, 0xB0, 0x40)); }
                        break;
                    case "EXT": extensions.Append(p[1] + " : " + p[2] + "\n"); break;
                }
            }
            catch (Exception ex) { Log("(donnée ignorée : " + l + " — " + ex.Message + ")"); }
        }

        void Stat(string[] p)
        {
            switch (p[1])
            {
                case "disk":
                    double libre = Nb(p[2]), total = Nb(p[3]);
                    C<TextBlock>("txtDisk").Text = Taille(libre) + " libres sur " + Taille(total);
                    Animer(C<ProgressBar>("pbDisk"), total > 0 ? (total - libre) / total * 100 : 0);
                    C<ProgressBar>("pbDisk").Foreground = new SolidColorBrush(total > 0 && libre / total < 0.15 ? Color.FromRgb(0xFF, 0x5A, 0x5A) : Color.FromRgb(0x4F, 0x8C, 0xFF));
                    C<StackPanel>("spSpace").Children.Clear();
                    break;
                case "ram":
                    double u = Nb(p[2]), t = Nb(p[3]);
                    C<TextBlock>("txtRam").Text = Taille(u) + " utilisés sur " + Taille(t);
                    C<ProgressBar>("pbRam").Value = t > 0 ? u / t * 100 : 0;
                    break;
                case "startup": C<TextBlock>("txtStartup").Text = p[2] + " programme(s) au démarrage"; break;
                case "health": C<TextBlock>("txtHealth").Text = p[2]; break;
                case "gpu": C<TextBlock>("txtGpu").Text = p[2]; break;
                case "power": C<TextBlock>("txtPower").Text = p[2]; break;
                case "machine": C<TextBlock>("txtMachine").Text = p[2]; break;
                case "portable":
                    portable = p[2] == "1";
                    C<TextBlock>("txtPowerOpt").Text = portable ? "Plan d'alimentation « Équilibré »" : "Plan d'alimentation « Performances élevées »";
                    C<TextBlock>("txtPowerSub").Text = portable ? "PC portable détecté : meilleur compromis entre batterie et performances" : "PC de bureau détecté : le processeur reste à pleine vitesse";
                    C<TextBlock>("txtMachine").Text += portable ? "\nPC portable" : "\nPC de bureau";
                    break;
            }
        }

        // ------------------------------------------------------ éléments visuels
        string[] pointInfo;
        int quarConnue = -1;
        string protNiveau = "";
        DispatcherTimer protTimer;

        void EtatProtection(string niv, string titre, string detail)
        {
            string coul = niv == "ok" ? "#2FB574" : niv == "warn" ? "#FFB040" : "#FF5A5A";
            C<TextBlock>("txtProtTitre").Text = T(titre);
            C<TextBlock>("txtProtDetail").Text = detail;
            C<TextBlock>("icoProtection").Foreground = Brush(coul);
            C<Border>("bdProtection").BorderBrush = Brush(coul);
            C<Border>("bdProtection").Background = Brush(niv == "ok" ? "#1B2B22" : niv == "warn" ? "#2E2618" : "#331B1B");
            C<Button>("btnProtReparer").Visibility = niv == "ok" ? Visibility.Collapsed : Visibility.Visible;
            if (niv == "bad" && protNiveau != "bad") Bulle(T("Protection coupée"), T("L'antivirus ne protège plus ce PC. Ouvre l'Optimiseur et clique sur « Réparer la protection »."));
            protNiveau = niv;
            IconeEtat(coul, niv == "ok" ? T("PC protégé") : T(titre));
        }

        // Petite pastille de couleur sur l'icône près de l'horloge (vert / orange / rouge)
        void IconeEtat(string hex, string texte)
        {
            try
            {
                System.Drawing.Icon baseIco = System.Drawing.Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location);
                using (System.Drawing.Bitmap bmp = new System.Drawing.Bitmap(32, 32))
                {
                    using (System.Drawing.Graphics g = System.Drawing.Graphics.FromImage(bmp))
                    {
                        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
                        g.DrawIcon(new System.Drawing.Icon(baseIco, 32, 32), new System.Drawing.Rectangle(0, 0, 32, 32));
                        System.Drawing.Color c = System.Drawing.ColorTranslator.FromHtml(hex);
                        g.FillEllipse(new System.Drawing.SolidBrush(System.Drawing.Color.FromArgb(30, 30, 40)), 15, 15, 17, 17);
                        g.FillEllipse(new System.Drawing.SolidBrush(c), 17, 17, 13, 13);
                    }
                    System.Drawing.Icon ancien = icone.Icon;
                    icone.Icon = System.Drawing.Icon.FromHandle(bmp.GetHicon());
                }
                string t = "Optimiseur PC — " + texte;
                icone.Text = t.Length > 63 ? t.Substring(0, 63) : t;
            }
            catch { }
        }

        void DemarrerSurveillanceProtection()
        {
            protTimer = new DispatcherTimer { Interval = TimeSpan.FromMinutes(15) };
            protTimer.Tick += async (o, e) => { if (!occupe) { try { await Lancer("Protection", null); } catch { } } };
            protTimer.Start();
        }

        async Task ListerQuarantaine()
        {
            C<StackPanel>("spQuar").Children.Clear();
            C<TextBlock>("txtQuarEtat").Text = T("Recherche…");
            await Executer("Quarantaine", false, new Etape("QuarantaineListe", null, "Liste de la quarantaine"));
            int n = C<StackPanel>("spQuar").Children.Count;
            C<TextBlock>("txtQuarEtat").Text = n == 0 ? T("Aucun fichier dangereux en quarantaine.") : n + " " + T("élément(s) bloqué(s)");
        }

        void AjouterQuarantaine(string[] p)
        {
            // QUAR | id | nom | date | origine | taille | source
            string id = p[1];
            bool defender = id.StartsWith("defender:");
            Border carte = new Border { Background = Brush("#22222F"), CornerRadius = new CornerRadius(8), Padding = new Thickness(12, 10, 12, 10), Margin = new Thickness(0, 0, 0, 8) };
            DockPanel dp = new DockPanel();
            StackPanel boutons = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            DockPanel.SetDock(boutons, Dock.Right);
            dp.Children.Add(boutons);
            StackPanel info = new StackPanel();
            info.Children.Add(new TextBlock { Text = p[2], FontWeight = FontWeights.SemiBold, Foreground = Brush("White"), TextWrapping = TextWrapping.Wrap });
            info.Children.Add(new TextBlock { Text = p[6] + "  •  " + p[3] + (p[4] != "" ? "\n" + T("Venait de") + " : " + p[4] : ""), FontSize = 12, Foreground = Brush("#9A9AB0"), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 3, 0, 0) });
            dp.Children.Add(info);
            if (defender)
            {
                Button b = new Button { Content = T("Ouvrir Sécurité Windows"), Style = (Style)Win.FindResource("Btn2"), Margin = new Thickness(8, 0, 0, 0) };
                b.Click += (o, e) => Ouvrir("windowsdefender://threathistory");
                boutons.Children.Add(b);
            }
            else
            {
                Button sup = new Button { Content = T("Supprimer définitivement"), Style = (Style)Win.FindResource("Btn"), Margin = new Thickness(8, 0, 0, 0), Background = Brush("#C0504D") };
                sup.Click += async (o, e) =>
                {
                    if (occupe || !Confirmer(T("Supprimer définitivement ce fichier dangereux ?") + "\n\n" + p[2])) return;
                    await Executer("Quarantaine", false, new Etape("QuarantaineSuppr", id, "Suppression du fichier en quarantaine"));
                    await ListerQuarantaine(); await Lancer("Protection", null);
                };
                Button res = new Button { Content = T("Restaurer"), Style = (Style)Win.FindResource("Btn2"), Margin = new Thickness(8, 0, 0, 0) };
                res.Click += async (o, e) =>
                {
                    if (occupe) return;
                    if (MessageBox.Show(Win, T("ATTENTION : ce fichier a été reconnu comme dangereux.") + "\n\n" + T("Ne le restaure que si tu es absolument sûr qu'il s'agit d'une erreur (par exemple un logiciel que tu connais bien).") + "\n\n" + T("Restaurer quand même ?"),
                        "Optimiseur PC", MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return;
                    await Executer("Quarantaine", false, new Etape("QuarantaineRestaurer", id, "Restauration du fichier"));
                    await ListerQuarantaine(); await Lancer("Protection", null);
                };
                boutons.Children.Add(res); boutons.Children.Add(sup);
            }
            carte.Child = dp;
            C<StackPanel>("spQuar").Children.Add(carte);
        }

        void AjouterSante(string niveau, string libelle, string detail)
        {
            StackPanel l = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 4, 0, 4) };
            l.Children.Add(new System.Windows.Shapes.Ellipse { Width = 10, Height = 10, Margin = new Thickness(0, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center,
                Fill = Brush(niveau == "ok" ? "#2FB574" : niveau == "warn" ? "#FFB040" : "#FF5A5A") });
            l.Children.Add(new TextBlock { Text = T(libelle), Width = 190, Foreground = Brush("#E8E8F0"), VerticalAlignment = VerticalAlignment.Center });
            l.Children.Add(new TextBlock { Text = detail, Foreground = Brush("#9A9AB0"), TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center });
            C<StackPanel>("spSante").Children.Add(l);
        }

        void AjouterTexte(StackPanel sp, string t)
        {
            sp.Children.Add(new TextBlock { Text = t, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 3, 0, 3), Foreground = Brush("#C8C8D8") });
        }

        void AjouterLigneTaille(StackPanel sp, string libelle, double octets, bool gras)
        {
            Grid g = new Grid { Margin = new Thickness(0, 5, 0, 5) };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            TextBlock a = new TextBlock { Text = libelle, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = Brush("#C8C8D8") };
            TextBlock b = new TextBlock { Text = Taille(octets), FontWeight = FontWeights.SemiBold, Margin = new Thickness(16, 0, 0, 0),
                                          Foreground = octets >= 10737418240 ? Brush("#FFB040") : Brush("#FFFFFF") };
            Grid.SetColumn(b, 1);
            g.Children.Add(a); g.Children.Add(b);
            sp.Children.Add(g);
        }

        async Task RemplirDemarrage()
        {
            C<StackPanel>("spStartup").Children.Clear();
            await Executer("Démarrage", false, new Etape("DemarrageListe", null, "Lecture des programmes au démarrage"));
        }

        void AjouterDemarrage(string nom, bool actif, string appr, string cmd)
        {
            Border carte = new Border { Background = Brush("#22222F"), CornerRadius = new CornerRadius(10), Padding = new Thickness(18, 12, 18, 12), Margin = new Thickness(0, 0, 14, 10) };
            Grid g = new Grid();
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            StackPanel txt = new StackPanel();
            txt.Children.Add(new TextBlock { Text = nom, FontWeight = FontWeights.SemiBold, Foreground = Brush("White") });
            txt.Children.Add(new TextBlock { Text = cmd, FontSize = 12, Foreground = Brush("#8A8AA0"), TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(0, 3, 0, 0) });
            CheckBox cb = new CheckBox { IsChecked = actif, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(16, 0, 0, 0), ToolTip = "Allumé = le programme se lance tout seul au démarrage du PC. Éteint = il ne se lance plus, mais reste installé : tu peux le rallumer quand tu veux." };
            cb.Click += async (o, e) =>
            {
                bool cible = cb.IsChecked == true;
                if (occupe) { cb.IsChecked = !cible; return; }
                await Executer("Démarrage", true, new Etape("DemarrageBascule", appr + "|" + nom + "|" + (cible ? "1" : "0"), (cible ? "Réactivation de " : "Désactivation de ") + nom));
            };
            Grid.SetColumn(cb, 1);
            g.Children.Add(txt); g.Children.Add(cb);
            carte.Child = g;
            C<StackPanel>("spStartup").Children.Add(carte);
            Apparaitre(carte);
        }

        void AjouterAdware(string[] p)
        {
            // ADW | categorie | titre | detail | typeCorrection | donnee
            string cat = p[1], titre = p[2], detail = p[3], type = p[4], donnee = p.Length > 5 ? p[5] : "";
            Border carte = new Border { Background = Brush("#2B2430"), CornerRadius = new CornerRadius(10), Padding = new Thickness(16, 10, 16, 10), Margin = new Thickness(0, 0, 0, 8),
                                        BorderBrush = Brush("#FFB040"), BorderThickness = new Thickness(3, 0, 0, 0) };
            Grid g = new Grid();
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            StackPanel t = new StackPanel();
            t.Children.Add(new TextBlock { Text = cat.ToUpper(), FontSize = 11, FontWeight = FontWeights.Bold, Foreground = Brush("#FFB040") });
            t.Children.Add(new TextBlock { Text = titre, FontWeight = FontWeights.SemiBold, Foreground = Brush("White"), TextWrapping = TextWrapping.Wrap });
            t.Children.Add(new TextBlock { Text = detail, FontSize = 12, Foreground = Brush("#9A9AB0"), TextWrapping = TextWrapping.Wrap });
            g.Children.Add(t);
            string libelle = type == "uninstall" ? "Désinstaller" : type == "ext" ? "Comment faire" : "Corriger";
            Button b = new Button { Content = libelle, Style = (Style)Win.FindResource("Btn2"), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(14, 0, 0, 0),
                                    ToolTip = type == "uninstall" ? "Lance le désinstalleur du programme, comme dans Paramètres > Applications."
                                            : type == "ext" ? "Explique comment retirer cette extension de ton navigateur."
                                            : "Remet le réglage normal. L'ancien réglage est sauvegardé avant." };
            boutons.Add(b);
            b.Click += async (o, e) =>
            {
                if (occupe) return;
                if (type == "ext")
                {
                    MessageBox.Show(Win, "Ouvre " + donnee + ", va dans le menu Extensions et supprime « " + titre + " » si tu ne l'as pas installée toi-même.", "Optimiseur PC");
                    return;
                }
                if (!Confirmer(libelle + " :\n" + titre + "\n\n" + detail + "\n\nUne sauvegarde est faite avant la modification.")) return;
                await Executer("Sécurité", true, new Etape("AdwareFix", type + "|" + donnee, libelle + " : " + titre));
                b.IsEnabled = false; b.Content = "Traité ✓";
                boutons.Remove(b);
            };
            Grid.SetColumn(b, 1);
            g.Children.Add(b);
            carte.Child = g;
            C<StackPanel>("spAdw").Children.Add(carte);
            Apparaitre(carte);
        }

        async Task LireDisques()
        {
            C<StackPanel>("spDisks").Children.Clear();
            barresDisques.Clear(); legendesDisques.Clear(); segsDisques.Clear(); panneauxDisques.Clear(); taillesDisques.Clear(); segChoisi = null; curseur = null;
            cGain = 0;
            await Executer("Disques", false, new Etape("Disques", null, "Inventaire des disques"));
        }

        // ------------------------------------------------ disques et éditeur de partitions
        class Seg
        {
            public string Disque, Num, Lettre, Type, Nom;
            public double Taille, Offset, Dispo = -1;   // Dispo : espace libre à l'intérieur de la partition (-1 = inconnu)
            public bool Libre { get { return Type == "Non alloué"; } }
            public bool DisqueSysteme;
            // Une partition « cachée » n'est protégée que sur le disque de Windows (sur un disque externe, on peut la rendre accessible)
            public bool Protegee { get { return Type == "Démarrage (EFI)" || Type == "Réservée" || Type == "Récupération" || (Type == "Cachée" && DisqueSysteme); } }
            public string Titre { get { return (Lettre != "" ? Lettre + " " : "") + (Libre ? "Espace libre" : Type == "Cachée" ? "Partition cachée" : Type) + (Nom != "" && !Nom.Equals(Type, StringComparison.OrdinalIgnoreCase) ? " « " + Nom + " »" : ""); } }
        }
        Dictionary<string, List<Seg>> segsDisques = new Dictionary<string, List<Seg>>();
        Dictionary<string, Border> panneauxDisques = new Dictionary<string, Border>();
        Dictionary<string, double> taillesDisques = new Dictionary<string, double>();
        HashSet<string> disquesSysteme = new HashSet<string>();
        Dictionary<string, string[]> infosDisques = new Dictionary<string, string[]>();
        Seg segChoisi;
        Slider curseur;
        TextBlock txtCurseur;
        Button btnAppliquerPart;

        void AjouterDisque(string[] p)
        {
            // DISK | num | nom | media | bus | taille | style | systeme | etat
            string num = p[1];
            bool sys = p[7] == "1";
            string media = p[3] == "SSD" ? "SSD" : p[3] == "HDD" ? "Disque dur" : p[4] == "USB" ? "Disque externe" : "Disque";
            string bus = p[4] == "Unspecified" || p[4] == "Unknown" ? "" : p[4];
            string etat = p[8] == "Healthy" ? "bon état" : p[8] == "Warning" ? "à surveiller" : p[8] == "Unhealthy" ? "en mauvais état" : p[8];
            Border carte = new Border { Background = Brush("#1B1B28"), CornerRadius = new CornerRadius(10), Padding = new Thickness(16, 12, 16, 12), Margin = new Thickness(0, 6, 0, 6),
                                        BorderBrush = sys ? Brush("#4F8CFF") : Brush("#33334A"), BorderThickness = new Thickness(1) };
            StackPanel sp = new StackPanel();
            sp.Children.Add(new TextBlock { Text = "Disque " + num + " — " + p[2] + (sys ? "   (disque de Windows)" : ""), FontWeight = FontWeights.SemiBold, Foreground = Brush("White"), TextWrapping = TextWrapping.Wrap });
            // ligne d'infos : taille • type • GPT/MBR • état (pastille de couleur)
            WrapPanel infos = new WrapPanel { Margin = new Thickness(0, 3, 0, 8) };
            infos.Children.Add(new TextBlock { Text = Taille(Nb(p[5])) + "  •  " + media + (bus != "" ? " " + bus : "") + "  •  " + (p[6] == "GPT" ? "GPT (moderne)" : p[6] == "MBR" ? "MBR (ancien)" : p[6] == "RAW" ? "non initialisé" : p[6]) + "  •  ",
                                               FontSize = 12.5, Foreground = Brush("#9A9AB0"),
                                               ToolTip = "GPT ou MBR : la façon dont le disque est organisé. Pour cloner, le nouveau disque doit être dans le même mode que l'ancien (les outils de clonage s'en occupent)." });
            string coulEtat = p[8] == "Healthy" ? "#2FB574" : p[8] == "Warning" ? "#FFB040" : "#FF5A5A";
            infos.Children.Add(new Border { Width = 8, Height = 8, CornerRadius = new CornerRadius(4), Background = Brush(coulEtat), Margin = new Thickness(0, 0, 5, 0), VerticalAlignment = VerticalAlignment.Center });
            infos.Children.Add(new TextBlock { Text = etat, FontSize = 12.5, Foreground = Brush(coulEtat), ToolTip = "Clic droit sur le disque > Santé du disque pour le détail (température, usure, erreurs)." });
            sp.Children.Add(infos);
            Grid barre = new Grid { Height = 34, Cursor = Cursors.Hand };
            sp.Children.Add(new Border { CornerRadius = new CornerRadius(6), ClipToBounds = true, Child = barre, Background = Brush("#2A2A3C") });
            WrapPanel legende = new WrapPanel { Margin = new Thickness(0, 6, 0, 0) };
            sp.Children.Add(legende);
            Border panneau = new Border { Visibility = Visibility.Collapsed, Background = Brush("#22223A"), CornerRadius = new CornerRadius(8), Padding = new Thickness(14, 12, 14, 12), Margin = new Thickness(0, 10, 0, 0) };
            sp.Children.Add(panneau);
            carte.Child = sp;
            infosDisques[num] = p;
            carte.ContextMenu = MenuDisque(num);
            C<StackPanel>("spDisks").Children.Add(carte);
            Apparaitre(carte);
            barresDisques[num] = barre; legendesDisques[num] = legende; panneauxDisques[num] = panneau;
            segsDisques[num] = new List<Seg>();
            taillesDisques[num] = Nb(p[5]);
            if (sys) disquesSysteme.Add(num); else disquesSysteme.Remove(num);
        }

        void AjouterPartition(string[] p)
        {
            // PART | disque | lettre | type | nom | taille | numéro | offset
            string num = p[1];
            if (!segsDisques.ContainsKey(num)) return;
            Seg s = new Seg { Disque = num, Lettre = p[2], Type = p[3], Nom = p[4], Taille = Nb(p[5]), Num = p.Length > 6 ? p[6] : "", Offset = p.Length > 7 ? Nb(p[7]) : 0, Dispo = p.Length > 8 && p[8] != "" ? Nb(p[8]) : -1, DisqueSysteme = disquesSysteme.Contains(num) };
            segsDisques[num].Add(s);
            DessinerBarre(num, null);
            DessinerLegende(num);
        }

        static string CouleurSeg(Seg s)
        {
            return s.Type == "Windows" ? "#4F8CFF" : s.Libre ? "#3A3A48" : s.Type == "Données" ? "#2FB574" : s.Type == "Nouvelle" ? "#FFB040" : "#8A6FD8";
        }

        static string AideSeg(Seg s)
        {
            return s.Type == "Windows" ? "La partition où Windows et tes programmes sont installés. Clique pour changer sa taille."
                 : s.Libre ? "Espace du disque qui n'est utilisé par rien. Clique pour y créer une partition."
                 : s.Type == "Récupération" ? "Partition cachée qui contient les outils de dépannage de Windows. À ne pas toucher."
                 : s.Type == "Démarrage (EFI)" ? "Petite partition cachée indispensable pour démarrer Windows. À ne jamais toucher."
                 : s.Type == "Réservée" ? "Petite partition cachée réservée par Windows."
                 : s.Type == "Cachée" && !s.DisqueSysteme ? "Partition cachée : Windows ne l'affiche pas. Clic droit > « Rendre accessible » pour lui donner une lettre."
                 : "Partition de données. Clique pour changer sa taille ou la supprimer.";
        }

        // apercu : liste de segments à afficher à la place des vrais (pendant qu'on bouge le curseur)
        void DessinerBarre(string num, List<Seg> apercu)
        {
            Grid barre = barresDisques[num];
            barre.Children.Clear(); barre.ColumnDefinitions.Clear();
            foreach (Seg s in apercu ?? segsDisques[num])
            {
                if (s.Taille <= 0) continue;
                barre.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(s.Taille, 1), GridUnitType.Star), MinWidth = 6 });
                bool choisi = segChoisi != null && (apercu == null ? s == segChoisi : (s.Type == "Nouvelle" || (!s.Libre && s.Num == segChoisi.Num && s.Offset == segChoisi.Offset)));
                bool avecDispo = apercu == null && s.Dispo >= 0 && s.Dispo <= s.Taille;
                Border b = new Border { Background = Brush(CouleurSeg(s)), BorderBrush = choisi ? Brushes.White : Brush("#1B1B28"), BorderThickness = choisi ? new Thickness(2) : new Thickness(0, 0, 2, 0),
                                        ToolTip = s.Titre + " — " + Taille(s.Taille) + (avecDispo ? "\n" + T("Utilisé") + " : " + Taille(s.Taille - s.Dispo) + "  •  " + T("Disponible") + " : " + Taille(s.Dispo) : "") + "\n" + AideSeg(s) };
                Grid interieur = new Grid();
                if (avecDispo)
                {
                    // partie occupée (couleur pleine) puis partie libre (même couleur, très claire)
                    interieur.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(s.Taille - s.Dispo, 0.0001), GridUnitType.Star) });
                    interieur.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(s.Dispo, 0.0001), GridUnitType.Star) });
                    Border libre = new Border { Background = Brushes.White, Opacity = 0.22 };
                    Grid.SetColumn(libre, 1);
                    interieur.Children.Add(libre);
                }
                if (s.Taille > taillesDisques[num] * 0.12)
                {
                    TextBlock tx = new TextBlock { Text = s.Titre + "  " + Taille(s.Taille) + (avecDispo ? "  (" + Taille(s.Dispo) + " " + T("libres") + ")" : ""), Foreground = Brushes.White, FontSize = 11.5, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 4, 0), TextTrimming = TextTrimming.CharacterEllipsis };
                    Grid.SetColumnSpan(tx, 2);
                    interieur.Children.Add(tx);
                }
                b.Child = interieur;
                Seg cible = s;
                if (apercu == null) { b.MouseLeftButtonUp += (o, e) => ChoisirPartition(cible); b.ContextMenu = MenuPartition(cible); }
                Grid.SetColumn(b, barre.ColumnDefinitions.Count - 1);
                barre.Children.Add(b);
            }
        }

        void DessinerLegende(string num)
        {
            WrapPanel lg = legendesDisques[num];
            lg.Children.Clear();
            foreach (Seg s in segsDisques[num])
            {
                StackPanel l = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 16, 2), ToolTip = AideSeg(s), Cursor = Cursors.Hand };
                l.Children.Add(new Border { Width = 10, Height = 10, CornerRadius = new CornerRadius(2), Background = Brush(CouleurSeg(s)), Margin = new Thickness(0, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center });
                l.Children.Add(new TextBlock { Text = s.Titre + " : " + Taille(s.Taille) + (s.Dispo >= 0 ? " — " + Taille(s.Dispo) + " " + T("disponibles") : ""), FontSize = 12, Foreground = Brush("#C8C8D8") });
                Seg cible = s;
                l.MouseLeftButtonUp += (o, e) => ChoisirPartition(cible);
                l.ContextMenu = MenuPartition(cible);
                lg.Children.Add(l);
            }
            double dispoTotal = 0; bool connu = false;
            foreach (Seg s in segsDisques[num]) { if (s.Dispo >= 0) { dispoTotal += s.Dispo; connu = true; } else if (s.Libre) { dispoTotal += s.Taille; connu = true; } }
            if (connu)
            {
                lg.Children.Add(new TextBlock { Text = T("Espace disponible sur ce disque") + " : " + Taille(dispoTotal), FontSize = 12.5, FontWeight = FontWeights.SemiBold, Foreground = Brush("White"), Margin = new Thickness(0, 2, 16, 2),
                    ToolTip = T("Place libre dans les partitions, plus l'espace non alloué (non utilisé par une partition).") });
            }
        }

        Seg Suivant(Seg s)
        {
            List<Seg> l = segsDisques[s.Disque];
            int i = l.IndexOf(s);
            return i >= 0 && i + 1 < l.Count ? l[i + 1] : null;
        }

        void FermerPanneaux()
        {
            foreach (KeyValuePair<string, Border> kv in panneauxDisques) { kv.Value.Visibility = Visibility.Collapsed; kv.Value.Child = null; DessinerBarre(kv.Key, null); }
        }

        void ChoisirPartition(Seg s)
        {
            if (occupe) return;
            if (!s.Protegee && C<CheckBox>("chkPartRisque").IsChecked != true)
            {
                if (MessageBox.Show(Win, "⚠ RISQUE DE PERTE DE DONNÉES\n\nModifier les partitions peut faire perdre des fichiers en cas de mauvaise manipulation, de coupure de courant ou de disque défaillant.\n\nAs-tu sauvegardé tes fichiers importants, et acceptes-tu de prendre ce risque ?",
                    "Disques et partitions", MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return;
                C<CheckBox>("chkPartRisque").IsChecked = true;
            }
            FermerPanneaux();
            segChoisi = s;
            DessinerBarre(s.Disque, null);
            Border panneau = panneauxDisques[s.Disque];
            StackPanel sp = new StackPanel();
            sp.Children.Add(new TextBlock { Text = s.Titre + " — " + Taille(s.Taille), FontSize = 15, FontWeight = FontWeights.SemiBold, Foreground = Brush("White") });
            if (s.Dispo >= 0) sp.Children.Add(new TextBlock { Text = T("Utilisé") + " : " + Taille(s.Taille - s.Dispo) + "   •   " + T("Disponible") + " : " + Taille(s.Dispo), Foreground = Brush("White"), Margin = new Thickness(0, 4, 0, 0) });
            panneau.Child = sp;
            panneau.Visibility = Visibility.Visible;

            if (s.Protegee || (s.Num == "" && !s.Libre))
            {
                sp.Children.Add(new TextBlock { Text = AideSeg(s), Foreground = Brush("#C8C8D8"), Margin = new Thickness(0, 6, 0, 0), TextWrapping = TextWrapping.Wrap });
                AjouterBoutonFermer(sp);
                return;
            }

            txtCurseur = new TextBlock { FontSize = 14, Foreground = Brush("#FFD27A"), Margin = new Thickness(0, 10, 0, 4), TextWrapping = TextWrapping.Wrap };
            curseur = new Slider { Margin = new Thickness(0, 4, 0, 8), IsEnabled = false, SmallChange = 1073741824, LargeChange = 10737418240 };
            sp.Children.Add(new TextBlock { Text = s.Libre ? "Fais glisser le curseur pour choisir la taille de la nouvelle partition :" : "Fais glisser le curseur pour agrandir ou réduire :", Foreground = Brush("#C8C8D8"), Margin = new Thickness(0, 6, 0, 0) });
            sp.Children.Add(curseur);
            sp.Children.Add(txtCurseur);

            TextBox nom = null;
            if (s.Libre)
            {
                StackPanel ln = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 4, 0, 6) };
                ln.Children.Add(new TextBlock { Text = "Nom :", Foreground = Brush("#C8C8D8"), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 8, 0) });
                nom = new TextBox { Text = "Données", Width = 200, Padding = new Thickness(6, 3, 6, 3), MaxLength = 30 };
                ln.Children.Add(nom);
                sp.Children.Add(ln);
                curseur.Minimum = Math.Min(1073741824, s.Taille); curseur.Maximum = s.Taille; curseur.Value = s.Taille; curseur.IsEnabled = s.Taille >= 1073741824;
                if (!curseur.IsEnabled) txtCurseur.Text = "Trop petit pour créer une partition (moins de 1 Go).";
            }
            else txtCurseur.Text = "Calcul des tailles possibles…";

            curseur.ValueChanged += (o, e) => ApercuPartition(s);

            WrapPanel wb = new WrapPanel { Margin = new Thickness(0, 6, 0, 0) };
            btnAppliquerPart = new Button { Content = s.Libre ? "Créer la partition" : "Appliquer", Style = (Style)Win.FindResource("BtnGo"), Margin = new Thickness(0, 0, 10, 0), IsEnabled = false };
            TextBox nomF = nom;
            btnAppliquerPart.Click += async (o, e) => await AppliquerPartition(s, nomF);
            wb.Children.Add(btnAppliquerPart);
            if (!s.Libre && s.Type != "Windows")
            {
                Button sup = new Button { Content = "Supprimer cette partition", Style = (Style)Win.FindResource("Btn2"), Margin = new Thickness(0, 0, 10, 0), Foreground = Brush("#FF7A7A") };
                sup.Click += async (o, e) =>
                {
                    if (MessageBox.Show(Win, "SUPPRIMER " + s.Titre + " (" + Taille(s.Taille) + ") ?\n\n⚠ TOUS LES FICHIERS qu'elle contient seront PERDUS DÉFINITIVEMENT.\nIl n'y a pas de corbeille ni de retour en arrière.\n\nAs-tu copié ailleurs tout ce qui est important ?\n\nContinuer ?", "Supprimer une partition", MessageBoxButton.YesNo, MessageBoxImage.Warning) != MessageBoxResult.Yes) return;
                    await Executer("Partitions", false, new Etape("PartSuppr", s.Disque + "|" + s.Num, "Suppression de la partition"));
                    segChoisi = null; await LireDisques();
                };
                wb.Children.Add(sup);
            }
            Button fermer = new Button { Content = "Annuler", Style = (Style)Win.FindResource("Btn2") };
            fermer.Click += (o, e) => { segChoisi = null; FermerPanneaux(); };
            wb.Children.Add(fermer);
            sp.Children.Add(wb);
            sp.Children.Add(new TextBlock { Text = "⚠ Risque de perte de données en cas de mauvaise manipulation ou de coupure de courant : sauvegarde d'abord tes fichiers importants.", FontSize = 12, FontWeight = FontWeights.SemiBold, Foreground = Brush("#FF8A8A"), Margin = new Thickness(0, 10, 0, 0), TextWrapping = TextWrapping.Wrap });

            if (!s.Libre)
            {
                Task t = Executer("Partitions", false, new Etape("PartLimites", s.Disque + "|" + s.Num, "Tailles possibles pour " + s.Titre));
            }
            else ApercuPartition(s);
        }

        // ------------------------------------------------ v1.9.3 : menu du clic droit sur les disques et partitions
        MenuItem ElementMenu(string texte, string icone, Func<Task> action, bool actif = true)
        {
            MenuItem mi = new MenuItem { Header = T(texte), IsEnabled = actif };
            if (icone != null) mi.Icon = new TextBlock { Text = icone, FontFamily = new FontFamily("Segoe MDL2 Assets"), FontSize = 14, VerticalAlignment = VerticalAlignment.Center };
            if (action != null) mi.Click += async (o, e) => { if (occupe) { MessageBox.Show(Win, T("Patiente, une opération est déjà en cours."), "Optimiseur PC"); return; } await action(); };
            return mi;
        }

        // Menu du disque : reconstruit à chaque ouverture (les partitions sont connues à ce moment-là)
        ContextMenu MenuDisque(string num)
        {
            ContextMenu m = new ContextMenu();
            m.Items.Add(new MenuItem { Header = "…" });
            m.Opened += (o, e) => RemplirMenuDisque(m, num);
            return m;
        }

        void RemplirMenuDisque(ContextMenu m, string num)
        {
            m.Items.Clear();
            string[] p = infosDisques.ContainsKey(num) ? infosDisques[num] : new string[9];
            bool sys = disquesSysteme.Contains(num);
            string nomDisque = p[2] ?? ("Disque " + num);
            bool ssd = p[3] == "SSD";
            string style = p[6] ?? "";
            double taille = taillesDisques.ContainsKey(num) ? taillesDisques[num] : 0;
            bool vide = segsDisques.ContainsKey(num) && segsDisques[num].TrueForAll(x => x.Libre || x.Type == "Réservée");
            bool mbrPossible = taille <= 2199023255552.0;

            m.Items.Add(new MenuItem { Header = "Disque " + num + " — " + nomDisque + (sys ? "  (" + T("disque de Windows") + ")" : ""), IsEnabled = false, FontWeight = FontWeights.SemiBold });
            m.Items.Add(new Separator());
            // 1) Diagnostiquer (sans danger)
            m.Items.Add(ElementMenu("Santé du disque", "\uE9D9", async () => await Executer("Disques", false, new Etape("DisqueSante", num, "Santé du disque " + num))));
            m.Items.Add(ElementMenu("Test de surface (lecture seule, ne modifie rien)", "\uE9D5", async () =>
            {
                if (!Confirmer("Lancer le test de surface du disque " + num + " ?\n\nIl lit tout le disque sans rien modifier. La progression s'affiche en haut de cette page. Durée : environ 1 heure par 400 Go (plus en USB).")) return;
                LancerLong(num, T("Test de surface du disque") + " " + num + " — " + nomDisque, "DisqueSurface", num); await Task.FromResult(0);
            }));
            // 2) Réparer en gardant les fichiers
            m.Items.Add(ElementMenu("Réparer les secteurs défectueux (garde les fichiers)", "\uE90F", async () =>
            {
                if (!Confirmer("Réparer les secteurs défectueux du disque " + num + " ?\n\nChaque secteur est relu ; les secteurs abîmés sont mis de côté et leurs données déplacées quand c'est possible. Les fichiers sont conservés.\n\nC'est long (plusieurs heures pour un gros disque) et les partitions sont indisponibles pendant ce temps." + (sys ? "\n\nLa partition de Windows sera réparée au prochain redémarrage." : ""))) return;
                LancerLong(num, T("Réparation des secteurs du disque") + " " + num + " — " + nomDisque, "DisqueSecteurs", num); await Task.FromResult(0);
            }));
            if (!sys)
            {
                m.Items.Add(new Separator());
                // 3) Effacer
                MenuItem eff = ElementMenu("Effacer tout le disque et le préparer", "\uE74D", null);
                eff.Items.Add(ElementMenu("GPT + NTFS (PC récents, recommandé)", null, async () => await EffacerDisque(num, nomDisque, "NTFS", "GPT")));
                eff.Items.Add(ElementMenu("GPT + exFAT (clés USB, Mac, consoles)", null, async () => await EffacerDisque(num, nomDisque, "exFAT", "GPT")));
                eff.Items.Add(ElementMenu("MBR + NTFS (anciens PC)", null, async () => await EffacerDisque(num, nomDisque, "NTFS", "MBR"), mbrPossible));
                eff.Items.Add(ElementMenu("MBR + exFAT (TV, box, autoradios, consoles)", null, async () => await EffacerDisque(num, nomDisque, "exFAT", "MBR"), mbrPossible));
                eff.Items.Add(ElementMenu("MBR + FAT32 (très anciens appareils, 32 Go max)", null, async () => await EffacerDisque(num, nomDisque, "FAT32", "MBR"), taille <= 34359738368.0));
                m.Items.Add(eff);
                // 4) Remise à zéro complète (disques durs seulement)
                MenuItem zero = ElementMenu(ssd ? "Remise à zéro complète (inutile sur un SSD)" : "Remise à zéro complète (récupérer un disque en panne)", "\uE777", null, !ssd);
                zero.Items.Add(ElementMenu("GPT + NTFS", null, async () => await RemiseAZero(num, nomDisque, "GPT", "NTFS", taille)));
                zero.Items.Add(ElementMenu("GPT + exFAT", null, async () => await RemiseAZero(num, nomDisque, "GPT", "exFAT", taille)));
                zero.Items.Add(ElementMenu("MBR + NTFS", null, async () => await RemiseAZero(num, nomDisque, "MBR", "NTFS", taille), mbrPossible));
                zero.Items.Add(ElementMenu("MBR + exFAT", null, async () => await RemiseAZero(num, nomDisque, "MBR", "exFAT", taille), mbrPossible));
                m.Items.Add(zero);
                // 5) Convertir (disque vide)
                string autre = style == "GPT" ? "MBR" : "GPT";
                MenuItem conv = ElementMenu(vide ? "Convertir en " + autre : "Convertir en " + autre + " (le disque doit être vide)", "\uE8AB", async () =>
                {
                    if (!Confirmer("Convertir le disque " + num + " (vide) en " + autre + " ?")) return;
                    await Executer("Disques", false, new Etape("DisqueStyle", num + "|" + autre, "Conversion du disque " + num + " en " + autre));
                    await LireDisques();
                }, vide && (autre == "GPT" || mbrPossible) && style != "");
                m.Items.Add(conv);
            }
            m.Items.Add(new Separator());
            m.Items.Add(ElementMenu("Actualiser", "\uE72C", async () => await LireDisques()));
        }

        // ------------------------------------------------ v1.9.3 : opérations longues sur les disques, affichées dans la page (pas de fenêtre à part)
        class TacheDisque { public string Disque, Titre; public Process P; public ProgressBar Pb; public TextBlock Txt; public Border Ui; public DateTime Debut; public string Dernier = ""; }
        Dictionary<string, TacheDisque> tachesDisque = new Dictionary<string, TacheDisque>();
        DispatcherTimer minuterieTaches;

        void LancerLong(string disque, string titre, string action, string arg)
        {
            if (tachesDisque.ContainsKey(disque)) { MessageBox.Show(Win, T("Une opération est déjà en cours sur ce disque : attends qu'elle se termine."), "Optimiseur PC"); return; }
            TacheDisque td = new TacheDisque { Disque = disque, Titre = titre, Debut = DateTime.Now };
            StackPanel sp = new StackPanel();
            DockPanel tete = new DockPanel();
            Button annuler = new Button { Content = T("Annuler"), Style = (Style)Win.FindResource("Btn2"), Padding = new Thickness(12, 4, 12, 4), FontSize = 12.5 };
            DockPanel.SetDock(annuler, Dock.Right);
            tete.Children.Add(annuler);
            tete.Children.Add(new TextBlock { Text = titre, FontWeight = FontWeights.SemiBold, Foreground = Brush("White"), VerticalAlignment = VerticalAlignment.Center });
            sp.Children.Add(tete);
            td.Pb = new ProgressBar { Height = 8, Margin = new Thickness(0, 8, 0, 4), Maximum = 100, IsIndeterminate = true };
            sp.Children.Add(td.Pb);
            td.Txt = new TextBlock { Text = T("Démarrage…"), FontSize = 12.5, Foreground = Brush("#C8C8D8"), TextWrapping = TextWrapping.Wrap };
            sp.Children.Add(td.Txt);
            td.Ui = new Border { Child = sp, Background = Brush("#22223A"), CornerRadius = new CornerRadius(8), Padding = new Thickness(12, 10, 12, 10), Margin = new Thickness(0, 6, 0, 0) };
            C<StackPanel>("spTachesDisque").Children.Add(td.Ui);
            C<Border>("bdTachesDisque").Visibility = Visibility.Visible;
            annuler.Click += (o, e) =>
            {
                if (MessageBox.Show(Win, T("Arrêter cette opération ?") + "\n\n" + titre + "\n\n" + T("Un effacement arrêté en cours laisse le disque à moitié effacé : il faudra le relancer."), "Optimiseur PC", MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes) return;
                ArreterTache(td);
            };
            tachesDisque[disque] = td;
            Log(""); Log("▶ " + titre);

            string args = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + moteur + "\" -Action " + action + " -Dossier \"" + dossier + "\" -Arg \"" + arg.Replace("\"", "'") + "\"";
            ProcessStartInfo psi = new ProcessStartInfo("powershell.exe", args) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true };
            Encoding oem = Encoding.GetEncoding(CultureInfo.CurrentCulture.TextInfo.OEMCodePage);
            psi.StandardOutputEncoding = oem; psi.StandardErrorEncoding = oem;
            Process pr = new Process { StartInfo = psi, EnableRaisingEvents = true };
            pr.OutputDataReceived += (s2, e2) => { if (e2.Data != null) Win.Dispatcher.BeginInvoke(new Action(() => Ligne(e2.Data))); };
            pr.ErrorDataReceived += (s2, e2) => { if (!string.IsNullOrWhiteSpace(e2.Data)) Win.Dispatcher.BeginInvoke(new Action(() => Log("  [!] " + e2.Data))); };
            pr.Exited += (s2, e2) => Win.Dispatcher.BeginInvoke(new Action(async () =>
            {
                FinTache(td);
                Bulle(T("Opération terminée"), titre);
                if (!occupe && tachesDisque.Count == 0) await LireDisques();
            }));
            td.P = pr;
            pr.Start(); pr.BeginOutputReadLine(); pr.BeginErrorReadLine();

            if (minuterieTaches == null)
            {
                minuterieTaches = new DispatcherTimer { Interval = TimeSpan.FromSeconds(10) };
                minuterieTaches.Tick += (o, e) => { foreach (TacheDisque t in tachesDisque.Values) AfficherTache(t); };
            }
            minuterieTaches.Start();
        }

        void AfficherTache(TacheDisque td)
        {
            TimeSpan ecoule = DateTime.Now - td.Debut;
            td.Txt.Text = td.Dernier + (td.Dernier != "" ? "   •   " : "") + T("Durée") + " : " + ((int)ecoule.TotalHours).ToString() + " h " + ecoule.Minutes.ToString("00") + " min";
        }

        void ProgresTache(string[] p)
        {
            // DISKPROG | disque | pourcentage (-1 = inconnu) | texte
            TacheDisque td;
            if (p.Length < 3 || !tachesDisque.TryGetValue(p[1], out td)) return;
            int pc; int.TryParse(p[2], out pc);
            td.Pb.IsIndeterminate = pc < 0;
            if (pc >= 0) td.Pb.Value = pc;
            td.Dernier = (pc >= 0 ? pc + " %  -  " : "") + (p.Length > 3 ? p[3] : "");
            AfficherTache(td);
        }

        void FinTache(TacheDisque td)
        {
            if (!tachesDisque.ContainsKey(td.Disque)) return;
            tachesDisque.Remove(td.Disque);
            C<StackPanel>("spTachesDisque").Children.Remove(td.Ui);
            if (tachesDisque.Count == 0) { C<Border>("bdTachesDisque").Visibility = Visibility.Collapsed; if (minuterieTaches != null) minuterieTaches.Stop(); }
        }

        void ArreterTache(TacheDisque td)
        {
            // On arrête le moteur ET ce qu'il a lancé (chkdsk, diskpart)
            try { Process.Start(new ProcessStartInfo("taskkill.exe", "/PID " + td.P.Id + " /T /F") { CreateNoWindow = true, UseShellExecute = false }).WaitForExit(5000); } catch { }
            Log(titreArret(td));
            FinTache(td);
        }

        string titreArret(TacheDisque td) { return "■ " + td.Titre + " : " + T("arrêté."); }

        async Task RemiseAZero(string num, string nomDisque, string style, string fs, double taille)
        {
            int heures = Math.Max(1, (int)Math.Round(taille / 1073741824.0 / 360));
            if (MessageBox.Show(Win, "REMISE À ZÉRO COMPLÈTE du disque " + num + " (" + nomDisque + ") ?\n\nDes zéros sont écrits sur TOUT le disque : le disque en profite pour remplacer ses secteurs abîmés par des secteurs de réserve. C'est ce que font les outils payants de « formatage bas niveau ».\n\n⚠ TOUT le contenu est EFFACÉ DÉFINITIVEMENT.\nDurée : environ " + heures + " heure(s) sur un disque interne, beaucoup plus en USB.\nÀ la fin : une partition " + fs + " (" + style + ") prête à l'emploi.\n\nSi le disque contient des fichiers importants, copie-les d'abord.",
                "Remise à zéro complète", MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            if (MessageBox.Show(Win, "Dernière confirmation : effacer DÉFINITIVEMENT tout le disque " + num + " (" + nomDisque + ") ?", "Remise à zéro complète", MessageBoxButton.YesNo, MessageBoxImage.Stop, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            LancerLong(num, T("Remise à zéro complète du disque") + " " + num + " — " + nomDisque, "DisqueZero", num + "|" + style + "|" + fs); await Task.FromResult(0);
        }

        ContextMenu MenuPartition(Seg s)
        {
            ContextMenu m = new ContextMenu();
            m.Items.Add(new MenuItem { Header = s.Titre + " — " + Taille(s.Taille), IsEnabled = false, FontWeight = FontWeights.SemiBold });
            m.Items.Add(new Separator());
            if (s.Libre)
            {
                m.Items.Add(ElementMenu("Créer une partition ici…", "\uE710", async () => { ChoisirPartition(s); await Task.FromResult(0); }));
            }
            else
            {
                string id = s.Disque + "|" + s.Num;
                bool aNum = s.Num != "";
                if (s.Lettre == "" && aNum && !s.Protegee) m.Items.Add(ElementMenu("Rendre accessible (lui donner une lettre)", "\uE8A7", async () =>
                {
                    await Executer("Disques", false, new Etape("PartAcces", id, "Rendre accessible " + s.Titre));
                    segChoisi = null; await LireDisques();
                }));
                if (s.Lettre != "") m.Items.Add(ElementMenu("Ouvrir dans l'Explorateur", "\uE838", async () => { Process.Start("explorer.exe", s.Lettre + "\\"); await Task.FromResult(0); }));
                if (!s.Protegee && aNum) m.Items.Add(ElementMenu("Agrandir ou réduire…", "\uE740", async () => { ChoisirPartition(s); await Task.FromResult(0); }));
                if (aNum) m.Items.Add(ElementMenu("Vérifier l'état (sans rien modifier)", "\uE9D5", async () => await Executer("Disques", false, new Etape("PartVerifier", id, "Vérification de " + s.Titre))));
                if (aNum && !s.Protegee) m.Items.Add(ElementMenu("Réparer les erreurs", "\uE90F", async () =>
                {
                    string msg = s.Type == "Windows"
                        ? "Réparer " + s.Titre + " ?\n\nLa partition de Windows ne peut être réparée qu'au redémarrage : la réparation se fera au prochain démarrage du PC (quelques minutes)."
                        : "Réparer " + s.Titre + " ?\n\nLa partition sera indisponible quelques instants. Ferme d'abord les fichiers ouverts dessus.";
                    if (!Confirmer(msg)) return;
                    await Executer("Disques", false, new Etape("PartReparer", id, "Réparation de " + s.Titre));
                }));
                if (aNum && s.Lettre != "") m.Items.Add(ElementMenu("Réparer les secteurs défectueux (garde les fichiers)", "\uE90F", async () =>
                {
                    if (!Confirmer("Réparer les secteurs défectueux de " + s.Titre + " ?\n\nChaque secteur est relu ; les fichiers sont conservés. C'est long (plusieurs heures pour une grosse partition)." + (s.Type == "Windows" ? "\n\nPour Windows, cela se fera au prochain redémarrage." : ""))) return;
                    LancerLong(s.Disque, T("Réparation des secteurs de") + " " + s.Titre, "DisqueSecteurs", s.Disque + "|" + s.Num); await Task.FromResult(0);
                }));
                if (aNum && !s.Protegee && s.Type != "Windows")
                {
                    MenuItem fmt = ElementMenu("Formater", "\uE74D", null);
                    fmt.Items.Add(ElementMenu("NTFS (Windows, disques internes)", null, async () => await FormaterPartition(s, "NTFS")));
                    fmt.Items.Add(ElementMenu("exFAT (clés USB, Mac, consoles)", null, async () => await FormaterPartition(s, "exFAT")));
                    fmt.Items.Add(ElementMenu("FAT32 (anciens appareils, 32 Go max)", null, async () => await FormaterPartition(s, "FAT32"), s.Taille <= 34359738368.0));
                    m.Items.Add(fmt);
                    m.Items.Add(ElementMenu("Supprimer la partition", "\uE74D", async () => await SupprimerPartition(s)));
                }
            }
            m.Items.Add(new Separator());
            m.Items.Add(ElementMenu("Santé du disque", "\uE9D9", async () => await Executer("Disques", false, new Etape("DisqueSante", s.Disque, "Santé du disque " + s.Disque))));
            return m;
        }

        async Task FormaterPartition(Seg s, string fs)
        {
            if (MessageBox.Show(Win, "FORMATER " + s.Titre + " (" + Taille(s.Taille) + ") en " + fs + " ?\n\n⚠ TOUS LES FICHIERS qu'elle contient seront EFFACÉS DÉFINITIVEMENT.\nIl n'y a pas de corbeille ni de retour en arrière.\n\nAs-tu copié ailleurs tout ce qui est important ?",
                "Formater une partition", MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            if (MessageBox.Show(Win, "Dernière confirmation : effacer tout le contenu de " + s.Titre + " ?", "Formater une partition", MessageBoxButton.YesNo, MessageBoxImage.Stop, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            string nom = (s.Nom != "" ? s.Nom : "Données").Replace("|", " ");
            await Executer("Disques", false, new Etape("PartFormater", s.Disque + "|" + s.Num + "|" + fs + "|" + nom, "Formatage de " + s.Titre));
            segChoisi = null; await LireDisques();
        }

        async Task EffacerDisque(string num, string nomDisque, string fs, string style)
        {
            if (MessageBox.Show(Win, "EFFACER TOUT LE DISQUE " + num + " (" + nomDisque + ") ?\n\n⚠ TOUTES les partitions et TOUS les fichiers de ce disque seront EFFACÉS DÉFINITIVEMENT.\nIl n'y a pas de corbeille ni de retour en arrière.\n\nEnsuite, le disque aura une seule partition en " + fs + " (" + style + "), prête à l'emploi.\n\nAs-tu copié ailleurs tout ce qui est important ?",
                "Effacer un disque", MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            if (MessageBox.Show(Win, "Dernière confirmation : effacer TOUT le disque " + num + " (" + nomDisque + ") ?", "Effacer un disque", MessageBoxButton.YesNo, MessageBoxImage.Stop, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            await Executer("Disques", false, new Etape("DisqueEffacer", num + "|" + fs + "|Données|" + style, "Effacement du disque " + num));
            segChoisi = null; await LireDisques();
        }

        async Task SupprimerPartition(Seg s)
        {
            if (MessageBox.Show(Win, "SUPPRIMER " + s.Titre + " (" + Taille(s.Taille) + ") ?\n\n⚠ TOUS LES FICHIERS qu'elle contient seront PERDUS DÉFINITIVEMENT.\nIl n'y a pas de corbeille ni de retour en arrière.\n\nAs-tu copié ailleurs tout ce qui est important ?\n\nContinuer ?", "Supprimer une partition", MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            await Executer("Partitions", false, new Etape("PartSuppr", s.Disque + "|" + s.Num, "Suppression de la partition"));
            segChoisi = null; await LireDisques();
        }

        // ------------------------------------------------ v1.9.4.1 : quoi de neuf après une mise à jour
        static readonly string[] Nouveautes = {
            "Nouvel accueil : bouclier de protection, note de santé et gros bouton « Analyser » qui vérifie tout puis propose les réparations.",
            "Menu plus court : les outils techniques sont rangés dans « Outils avancés ».",
            "Démarrage plus rapide.",
            "Disques et partitions : clic droit pour vérifier, réparer, formater, rendre accessible une partition cachée, tester la surface, réparer les secteurs défectueux ou remettre un disque à zéro.",
            "Pastille de santé sur chaque disque.",
            "Mode Jeu automatique quand un jeu se lance, et coupé au redémarrage du PC.",
            "Bloqueur de publicités remis tout seul sur chaque nouvelle carte réseau.",
            "Thème clair ou sombre, ou comme Windows (Réglages).",
            "Résumé de l'entretien de la semaine près de l'horloge."
        };

        void QuoiDeNeuf()
        {
            string vue = LireReglage("VersionVue", "");
            EcrireReglage("VersionVue", VersionApp);
            bool dejaInstalle = vue != "" || LireReglage("ConfigAuto", "") != "";   // les versions d'avant la 1.9.4.1 n'enregistraient pas la version vue
            if (!dejaInstalle || vue == VersionApp) return;   // première installation, ou rien de nouveau
            Window w = new Window { Owner = Win, Width = 560, SizeToContent = SizeToContent.Height, WindowStartupLocation = WindowStartupLocation.CenterOwner, ResizeMode = ResizeMode.NoResize,
                                    Title = "Optimiseur PC", Background = (System.Windows.Media.Brush)Win.Resources["FondCarte"] ?? Brush("#1B1B28"), WindowStyle = WindowStyle.ToolWindow };
            StackPanel sp = new StackPanel { Margin = new Thickness(26, 22, 26, 20) };
            sp.Children.Add(new TextBlock { Text = T("Quoi de neuf ?"), FontSize = 22, FontWeight = FontWeights.SemiBold, Foreground = Brush("#4F8CFF") });
            sp.Children.Add(new TextBlock { Text = T("L'Optimiseur vient de passer à la version") + " " + VersionApp + ".", Foreground = Brush("#9A9AB0"), Margin = new Thickness(0, 4, 0, 14) });
            List<string> lignes = new List<string>();
            // 1) note intégrée à l'exe à la compilation (toujours la bonne, même installé par clé USB) ; 2) note reçue avec la mise à jour
            string notesMaj = "";
            try { using (Stream rs = Assembly.GetExecutingAssembly().GetManifestResourceStream("notes_version.txt")) if (rs != null) using (StreamReader rd = new StreamReader(rs, Encoding.UTF8)) notesMaj = rd.ReadToEnd().Trim().Replace("\r\n", "\\n").Replace("\n", "\\n"); } catch { }
            if (notesMaj == "" && LireReglage("NotesMajVersion", "") == VersionApp) notesMaj = LireReglage("NotesMaj", "");
            if (notesMaj.Trim() != "") lignes.AddRange(notesMaj.Replace("\\n", "\n").Split(new[] { '\n' }, StringSplitOptions.RemoveEmptyEntries));
            else if (VersionApp == "1.9.4.1") lignes.AddRange(Nouveautes);
            if (lignes.Count == 0) return;
            foreach (string n in lignes)
            {
                DockPanel l = new DockPanel { Margin = new Thickness(0, 0, 0, 8) };
                TextBlock puce = new TextBlock { Text = "\uE73E", FontFamily = new FontFamily("Segoe MDL2 Assets"), Foreground = Brush("#2FB574"), Margin = new Thickness(0, 3, 10, 0) };
                DockPanel.SetDock(puce, Dock.Left);
                l.Children.Add(puce);
                l.Children.Add(new TextBlock { Text = T(n), TextWrapping = TextWrapping.Wrap, Foreground = (System.Windows.Media.Brush)Win.Resources["TexteFort"] ?? Brush("White"), FontSize = 13.5 });
                sp.Children.Add(l);
            }
            Button ok = new Button { Content = T("C'est parti !"), Style = (Style)Win.FindResource("BtnGo"), HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 12, 0, 0), Padding = new Thickness(22, 8, 22, 8) };
            ok.Click += (o, e) => w.Close();
            sp.Children.Add(ok);
            w.Content = sp;
            w.ShowDialog();
        }

        void AjouterBoutonFermer(StackPanel sp)
        {
            Button f = new Button { Content = "Fermer", Style = (Style)Win.FindResource("Btn2"), HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 10, 0, 0) };
            f.Click += (o, e) => { segChoisi = null; FermerPanneaux(); };
            sp.Children.Add(f);
        }

        void LimitesPartition(string[] p)
        {
            // LIMITES | disque | numéro | min | max
            if (segChoisi == null || curseur == null || segChoisi.Disque != p[1] || segChoisi.Num != p[2]) return;
            double min = Nb(p[3]), max = Nb(p[4]);
            if (max <= 0 || max - min < 1073741824)
            {
                txtCurseur.Text = max <= 0 ? "Windows ne peut pas changer la taille de cette partition." : "Taille impossible à changer : pas d'espace libre juste après, et rien à réduire.";
                return;
            }
            curseur.Minimum = min; curseur.Maximum = max; curseur.Value = segChoisi.Taille;
            curseur.IsEnabled = true;
            ApercuPartition(segChoisi);
            txtCurseur.Text = "Entre " + Taille(min) + " et " + Taille(max) + ". Taille actuelle : " + Taille(segChoisi.Taille) + ".";
        }

        void ApercuPartition(Seg s)
        {
            if (curseur == null) return;
            double v = Math.Round(curseur.Value / 1073741824) * 1073741824;
            if (v > curseur.Maximum) v = curseur.Maximum;
            if (v < curseur.Minimum) v = curseur.Minimum;
            List<Seg> ap = new List<Seg>();
            foreach (Seg x in segsDisques[s.Disque]) ap.Add(new Seg { Disque = x.Disque, Num = x.Num, Lettre = x.Lettre, Type = x.Type, Nom = x.Nom, Taille = x.Taille, Offset = x.Offset });
            int i = segsDisques[s.Disque].IndexOf(s);
            if (s.Libre)
            {
                ap[i].Taille = s.Taille - v;
                ap.Insert(i, new Seg { Disque = s.Disque, Lettre = "", Type = "Nouvelle", Nom = "", Taille = v, Num = "" });
                txtCurseur.Text = "Nouvelle partition : " + Taille(v) + (s.Taille - v >= 1073741824 ? "  (il restera " + Taille(s.Taille - v) + " de libre)" : "");
                btnAppliquerPart.IsEnabled = v >= 1073741824;
            }
            else
            {
                double delta = v - s.Taille;
                ap[i].Taille = v;
                Seg suiv = Suivant(s);
                if (suiv != null && suiv.Libre) ap[i + 1].Taille = Math.Max(0, suiv.Taille - delta);
                else if (delta < 0) ap.Insert(i + 1, new Seg { Disque = s.Disque, Lettre = "", Type = "Non alloué", Nom = "", Taille = -delta, Num = "" });
                ap[i].Type = s.Type;
                txtCurseur.Text = "Nouvelle taille : " + Taille(v) + (Math.Abs(delta) < 536870912 ? "  (inchangée)" : delta > 0 ? "   →  +" + Taille(delta) + " pris sur l'espace libre" : "   →  libère " + Taille(-delta));
                btnAppliquerPart.IsEnabled = Math.Abs(delta) >= 536870912;
            }
            DessinerBarre(s.Disque, ap);
        }

        async Task AppliquerPartition(Seg s, TextBox nom)
        {
            if (C<CheckBox>("chkPartRisque").IsChecked != true) { MessageBox.Show(Win, "Coche d'abord la case « J'ai compris les risques » en haut de la page.", "Partitions"); return; }
            double v = Math.Round(curseur.Value / 1073741824) * 1073741824;
            if (v > curseur.Maximum) v = curseur.Maximum;
            if (s.Libre)
            {
                string n = nom != null ? nom.Text.Replace("|", " ").Trim() : "Données";
                if (MessageBox.Show(Win, "Créer une partition « " + n + " » de " + Taille(v) + " dans l'espace libre ?\n\n⚠ Vérifie bien que c'est le bon disque : une erreur de manipulation sur les partitions peut faire perdre des données.\n\nContinuer ?", "Partitions — risque de perte de données", MessageBoxButton.YesNo, MessageBoxImage.Warning) != MessageBoxResult.Yes) return;
                await Executer("Partitions", false, new Etape("PartCreer", s.Disque + "|" + s.Offset.ToString("0", CultureInfo.InvariantCulture) + "|" + v.ToString("0", CultureInfo.InvariantCulture) + "|" + n, "Création de la partition"));
            }
            else
            {
                if (MessageBox.Show(Win, (v < s.Taille ? "Réduire " : "Agrandir ") + s.Titre + " de " + Taille(s.Taille) + " à " + Taille(v) + " ?\n\n⚠ ATTENTION : toute modification de partition comporte un RISQUE DE PERTE DE DONNÉES (mauvaise manipulation, coupure de courant, disque fatigué).\n\nAs-tu sauvegardé tes fichiers importants ?\nSur un PC portable, branche-le sur secteur.\n\nContinuer ?", "Partitions — risque de perte de données", MessageBoxButton.YesNo, MessageBoxImage.Warning) != MessageBoxResult.Yes) return;
                await Executer("Partitions", false, new Etape("PartRedim", s.Disque + "|" + s.Num + "|" + v.ToString("0", CultureInfo.InvariantCulture), "Changement de taille"));
            }
            segChoisi = null;
            await LireDisques();
        }

        // ------------------------------------------------- surveillance en direct
        Moniteur moniteur;
        bool lectureEnCours;

        void DemarrerSurveillance()
        {
            try { moniteur = new Moniteur(); } catch (Exception ex) { Log("Surveillance indisponible : " + ex.Message); return; }
            DispatcherTimer t = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
            t.Tick += async (o, e) =>
            {
                if (lectureEnCours || !Win.IsVisible || Win.WindowState == WindowState.Minimized) return;
                lectureEnCours = true;
                try
                {
                    Mesures m = await Task.Run(() => moniteur.Lire());
                    Afficher(m);
                }
                catch { }
                finally { lectureEnCours = false; }
            };
            t.Start();
            Application.Current.Exit += (o, e) => { t.Stop(); moniteur.Dispose(); };
        }

        static SolidColorBrush CouleurCharge(double v)
        {
            return Brush(v >= 90 ? "#FF5A5A" : v >= 70 ? "#FFB040" : "#4F8CFF");
        }

        static SolidColorBrush CouleurTemp(double t, double chaud, double tropChaud)
        {
            return Brush(t >= tropChaud ? "#FF5A5A" : t >= chaud ? "#FFB040" : "#2FB574");
        }

        void Afficher(Mesures m)
        {
            if (m.Cpu >= 0)
            {
                C<TextBlock>("txtCpu").Text = m.Cpu.ToString("0") + " %";
                Animer(C<ProgressBar>("pbCpu"), m.Cpu);
                C<ProgressBar>("pbCpu").Foreground = CouleurCharge(m.Cpu);
                C<TextBlock>("txtCpuSub").Text = m.Cpu >= 90 ? "Très sollicité en ce moment" : m.Cpu >= 50 ? "Travaille" : "Au calme";
            }
            if (m.Ram >= 0)
            {
                C<TextBlock>("txtRam").Text = Taille(m.RamUtilisee) + " sur " + Taille(m.RamTotale) + "  (" + m.Ram.ToString("0") + " %)";
                Animer(C<ProgressBar>("pbRam"), m.Ram);
                C<ProgressBar>("pbRam").Foreground = CouleurCharge(m.Ram);
            }
            if (m.Gpu >= 0)
            {
                C<TextBlock>("txtGpuLoad").Text = m.Gpu.ToString("0") + " %";
                Animer(C<ProgressBar>("pbGpuLoad"), m.Gpu);
                C<ProgressBar>("pbGpuLoad").Foreground = CouleurCharge(m.Gpu);
            }
            else C<TextBlock>("txtGpuLoad").Text = "Non disponible";
            List<string> sous = new List<string>();
            if (m.Vram >= 0) sous.Add("Mémoire vidéo : " + Taille(m.Vram));
            if (m.VentiloGpu > 0) sous.Add("Ventilateur : " + m.VentiloGpu.ToString("0") + " tr/min");
            C<TextBlock>("txtGpuSub").Text = string.Join("  •  ", sous);

            TextBlock tt = C<TextBlock>("txtTemps");
            TextBlock ts = C<TextBlock>("txtTempsSub");
            List<string> titre = new List<string>();
            List<string> lignes = new List<string>();
            double pire = 0;
            if (m.TempCpu > 0)
            {
                titre.Add("CPU " + m.TempCpu.ToString("0") + " °C");
                lignes.Add("Processeur : " + m.TempCpu.ToString("0") + " °C (lu par " + m.SourceCpu + ")");
                pire = Math.Max(pire, m.TempCpu >= 95 ? 3 : m.TempCpu >= 85 ? 2 : 1);
                C<TextBlock>("txtCpuSub").Text += "  •  " + m.TempCpu.ToString("0") + " °C";
            }
            if (m.TempGpu > 0)
            {
                titre.Add("GPU " + m.TempGpu.ToString("0") + " °C");
                pire = Math.Max(pire, m.TempGpu >= 90 ? 3 : m.TempGpu >= 80 ? 2 : 1);
                C<TextBlock>("txtGpuSub").Text += (C<TextBlock>("txtGpuSub").Text != "" ? "  •  " : "") + m.TempGpu.ToString("0") + " °C";
            }
            else lignes.Add("Carte graphique : température non fournie par le pilote");
            if (m.TempZone > 0) lignes.Add("Capteur carte mère (ACPI) : " + m.TempZone.ToString("0") + " °C");
            if (m.TempCpu <= 0) lignes.Add("Processeur : Windows ne fournit pas sa température sur ce PC");
            tt.Text = titre.Count > 0 ? string.Join("  •  ", titre) : "—";
            tt.Foreground = pire >= 3 ? Brush("#FF5A5A") : pire >= 2 ? Brush("#FFB040") : pire >= 1 ? Brush("#2FB574") : Brush("White");
            ts.Text = string.Join("\n", lignes);
            ts.Foreground = Brush("#9A9AB0");
            C<Button>("btnCpuTemp").Visibility = m.TempCpu > 0 ? Visibility.Collapsed : Visibility.Visible;
        }

        // ===================================================== v1.3 : animations
        RotateTransform heroRot;
        ScaleTransform heroScale;
        DropShadowEffect heroLueur;
        RotateTransform heroRotLent;
        string heroInfo = "Tout vérifier et réparer";
        int derniereNote = -1;

        void PreparerHero()
        {
            Grid hero = C<Grid>("hero");
            heroScale = new ScaleTransform(1, 1);
            hero.RenderTransform = heroScale;
            heroRot = new RotateTransform(0);
            C<Grid>("heroArcHost").RenderTransform = heroRot;
            heroRotLent = new RotateTransform(0);
            C<Grid>("heroDashHost").RenderTransform = heroRotLent;
            heroRotLent.BeginAnimation(RotateTransform.AngleProperty, new DoubleAnimation(360, 0, TimeSpan.FromSeconds(16)) { RepeatBehavior = RepeatBehavior.Forever });
            heroLueur = new DropShadowEffect { Color = Color.FromRgb(0x4F, 0x8C, 0xFF), BlurRadius = 30, ShadowDepth = 0, Opacity = 0.55 };
            C<System.Windows.Shapes.Ellipse>("heroGlowEl").Effect = heroLueur;
            hero.MouseEnter += (o, e) => Zoom(1.05);
            hero.MouseLeave += (o, e) => Zoom(1.0);
            hero.MouseLeftButtonDown += (o, e) => { if (!occupe) Zoom(0.97); };
            hero.MouseLeftButtonUp += async (o, e) => { if (occupe) return; Zoom(1.05); await VerifierEtReparer(); };
            HeroOccupe(false);
        }

        void Zoom(double v)
        {
            DoubleAnimation a = new DoubleAnimation(v, TimeSpan.FromMilliseconds(180)) { EasingFunction = new QuadraticEase() };
            heroScale.BeginAnimation(ScaleTransform.ScaleXProperty, a);
            heroScale.BeginAnimation(ScaleTransform.ScaleYProperty, a);
        }

        void HeroOccupe(bool oui)
        {
            if (heroRot == null) return;
            double depart = heroRot.Angle % 360;
            DoubleAnimation tour = new DoubleAnimation(depart, depart + 360, TimeSpan.FromSeconds(oui ? 1.1 : 9)) { RepeatBehavior = RepeatBehavior.Forever };
            heroRot.BeginAnimation(RotateTransform.AngleProperty, tour);
            DoubleAnimation lueur = new DoubleAnimation(oui ? 22 : 18, oui ? 55 : 38, TimeSpan.FromSeconds(oui ? 0.6 : 1.8)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever, EasingFunction = new SineEase() };
            heroLueur.BeginAnimation(DropShadowEffect.BlurRadiusProperty, lueur);
            Color c1 = oui ? Color.FromRgb(0x7D, 0xE0, 0xA8) : Color.FromRgb(0x8F, 0xB4, 0xFF);
            Color c2 = oui ? Color.FromArgb(0x00, 0x2F, 0xB5, 0x74) : Color.FromArgb(0x00, 0x2F, 0x6F, 0xEB);
            C<System.Windows.Shapes.Path>("heroArc").Stroke = new LinearGradientBrush(c1, c2, new Point(0, 0), new Point(1, 1));
            C<TextBlock>("heroText").Text = T(oui ? "EN COURS" : "ANALYSER");
            C<Grid>("hero").Cursor = oui ? Cursors.Wait : Cursors.Hand;
            C<TextBlock>("heroSub").Text = oui ? T("Patiente…") : T(heroInfo);
        }

        async Task Analyser()
        {
            C<StackPanel>("spSante").Children.Clear();
            await Executer("Analyse", false, new Etape("Lot", "Analyse;Sante", "Analyse du PC et note de santé"));
            heroInfo = T("Dernière analyse à ") + DateTime.Now.ToString("HH:mm");
            C<TextBlock>("heroSub").Text = heroInfo;
        }

        // v1.9.3 : le gros bouton vérifie tout, puis propose les réparations utiles
        async Task VerifierEtReparer()
        {
            C<StackPanel>("spSante").Children.Clear();
            derniereNote = -1;
            await Executer("Vérification complète", false, new Etape("Lot", "Analyse;Sante;Protection", "Analyse du PC, note de santé et protection"));
            heroInfo = T("Dernière analyse à ") + DateTime.Now.ToString("HH:mm");
            C<TextBlock>("heroSub").Text = heroInfo;
            bool aReparer = false;
            if (protNiveau == "warn" || protNiveau == "bad")
            {
                aReparer = true;
                if (Confirmer(T("La protection du PC n'est pas complète.") + "\n\n" + T("La réparer maintenant ?")))
                    await Executer("Protection", false, new Etape("ProtectionReparer", null, "Réparation de la protection"));
            }
            if (derniereNote >= 0 && derniereNote < 80)
            {
                aReparer = true;
                await ToutOptimiser();
            }
            if (!aReparer)
                MessageBox.Show(Win, T("Tout va bien : ton PC est protégé et en bonne santé."), "Optimiseur PC", MessageBoxButton.OK, MessageBoxImage.Information);
        }

        void AnimerEntree(UIElement el, int delaiMs)
        {
            TranslateTransform t = new TranslateTransform(0, 18);
            el.RenderTransform = t;
            el.Opacity = 0;
            DoubleAnimation op = new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(300)) { BeginTime = TimeSpan.FromMilliseconds(delaiMs) };
            DoubleAnimation y = new DoubleAnimation(18, 0, TimeSpan.FromMilliseconds(380)) { BeginTime = TimeSpan.FromMilliseconds(delaiMs), EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
            el.BeginAnimation(UIElement.OpacityProperty, op);
            t.BeginAnimation(TranslateTransform.YProperty, y);
        }

        int compteurApparition = 0;
        DateTime derniereApparition = DateTime.MinValue;
        void Apparaitre(UIElement el)
        {
            // Effet « cascade » : les éléments ajoutés à la suite apparaissent l'un après l'autre
            if ((DateTime.Now - derniereApparition).TotalMilliseconds > 600) compteurApparition = 0;
            derniereApparition = DateTime.Now;
            AnimerEntree(el, Math.Min(compteurApparition++, 12) * 45);
        }

        static void Animer(ProgressBar pb, double v)
        {
            pb.BeginAnimation(ProgressBar.ValueProperty, new DoubleAnimation(v, TimeSpan.FromMilliseconds(600)) { EasingFunction = new QuadraticEase() });
        }

        // ===================================================== v1.3 : éléments
        static string ChoisirDossier(string titre)
        {
            using (System.Windows.Forms.FolderBrowserDialog d = new System.Windows.Forms.FolderBrowserDialog())
            {
                d.Description = titre;
                d.ShowNewFolderButton = true;
                return d.ShowDialog() == System.Windows.Forms.DialogResult.OK ? d.SelectedPath : null;
            }
        }

        Border Carte(string bordure)
        {
            return new Border { Background = Brush("#1B1B28"), CornerRadius = new CornerRadius(10), Padding = new Thickness(16, 10, 16, 10), Margin = new Thickness(0, 0, 0, 8),
                                BorderBrush = Brush(bordure), BorderThickness = new Thickness(3, 0, 0, 0) };
        }

        Button PetitBouton(string texte, string aide)
        {
            Button b = new Button { Content = texte, Style = (Style)Win.FindResource("Btn2"), Margin = new Thickness(8, 0, 0, 0), Padding = new Thickness(12, 6, 12, 6), FontSize = 12.5, ToolTip = aide, VerticalAlignment = VerticalAlignment.Center };
            boutons.Add(b);
            return b;
        }

        static string UrlCatalogue(string hwid)
        {
            // On garde la partie la plus utile de l'identifiant : BUS\VEN_xxxx&DEV_xxxx (ou VID/PID pour l'USB)
            string q = hwid;
            string[] morceaux = hwid.Split('&');
            if (morceaux.Length > 2) q = morceaux[0] + "&" + morceaux[1];
            return "https://www.catalog.update.microsoft.com/Search.aspx?q=" + Uri.EscapeDataString(q);
        }

        void AjouterPeripherique(string[] p)
        {
            // DEV | instance | nom | classe | probleme | hwid
            string id = p[1], nom = p[2], classe = p[3], pb = p[4], hw = p.Length > 5 ? p[5] : "";
            Border carte = Carte("#FF5A5A");
            Grid g = new Grid();
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            StackPanel t = new StackPanel();
            t.Children.Add(new TextBlock { Text = nom, FontWeight = FontWeights.SemiBold, Foreground = Brush("White"), TextWrapping = TextWrapping.Wrap });
            t.Children.Add(new TextBlock { Text = (classe != "" ? classe + " — " : "") + ExpliquerProbleme(pb), FontSize = 12, Foreground = Brush("#9A9AB0"), TextWrapping = TextWrapping.Wrap });
            g.Children.Add(t);
            StackPanel bs = new StackPanel { Orientation = Orientation.Horizontal };
            Button b1 = PetitBouton("Redémarrer", "Désactive puis réactive le périphérique. Règle souvent les blocages.");
            b1.Click += async (o, e) => { if (!occupe) await Executer("Périphérique", false, new Etape("PeriphRedemarrer", id, "Redémarrage de " + nom)); };
            Button b2 = PetitBouton("Réinstaller", "Retire le périphérique puis laisse Windows le redétecter et réinstaller son pilote.");
            b2.Click += async (o, e) =>
            {
                if (occupe || !Confirmer("Réinstaller « " + nom + " » ?\n\nWindows va le retirer puis le redétecter.")) return;
                await Executer("Périphérique", true, new Etape("PeriphReinstaller", id, "Réinstallation de " + nom));
            };
            bs.Children.Add(b1); bs.Children.Add(b2);
            if (hw != "")
            {
                Button b3 = PetitBouton("Catalogue", "Cherche le pilote de cet appareil dans le catalogue officiel Microsoft Update (identifiant : " + hw + ").");
                b3.Click += (o, e) => Ouvrir(UrlCatalogue(hw));
                bs.Children.Add(b3);
            }
            Button b4 = PetitBouton("TousLesDrivers", "Cherche le pilote de « " + nom + " » sur TousLesDrivers.com (site français de pilotes).");
            b4.Click += (o, e) => Ouvrir("https://www.google.com/search?q=" + Uri.EscapeDataString("site:touslesdrivers.com " + nom));
            bs.Children.Add(b4);
            Grid.SetColumn(bs, 1);
            g.Children.Add(bs);
            carte.Child = g;
            C<StackPanel>("spDevs").Children.Add(carte);
            Apparaitre(carte);
        }

        static string ExpliquerProbleme(string code)
        {
            switch (code)
            {
                case "CM_PROB_FAILED_INSTALL": case "CM_PROB_NOT_CONFIGURED": case "28": case "1": return "pilote manquant";
                case "CM_PROB_DISABLED": case "22": return "désactivé";
                case "CM_PROB_FAILED_START": case "10": return "n'arrive pas à démarrer";
                case "CM_PROB_FAILED_ADD": case "31": return "pilote défectueux";
                case "CM_PROB_DRIVER_FAILED_LOAD": case "39": return "pilote corrompu ou bloqué";
                case "CM_PROB_HARDWARE_DISABLED": case "29": return "désactivé dans le BIOS";
                case "CM_PROB_FAILED_POST_START": case "43": return "le matériel signale une erreur";
                default: return code == "" ? "erreur" : "erreur (" + code + ")";
            }
        }

        void AjouterPilote(string[] p)
        {
            // DRVI | appareil | fournisseur | version | date | vieux | hwid
            bool vieux = p[5] == "1";
            string hw = p.Length > 6 ? p[6] : "";
            Border carte = Carte(vieux ? "#FFB040" : "#2FB574");
            carte.Padding = new Thickness(14, 7, 14, 7); carte.Margin = new Thickness(0, 0, 0, 5);
            Grid g = new Grid();
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            StackPanel t = new StackPanel();
            t.Children.Add(new TextBlock { Text = p[1], Foreground = Brush("White"), TextTrimming = TextTrimming.CharacterEllipsis });
            t.Children.Add(new TextBlock { Text = p[2] + " — version " + p[3], FontSize = 12, Foreground = Brush("#9A9AB0"), TextTrimming = TextTrimming.CharacterEllipsis });
            g.Children.Add(t);
            string date = p[4];
            try { date = DateTime.ParseExact(p[4], "yyyy-MM-dd", CultureInfo.InvariantCulture).ToString("dd/MM/yyyy"); } catch { }
            TextBlock d = new TextBlock { Text = date, Foreground = vieux ? Brush("#FFB040") : Brush("#C8C8D8"), FontWeight = vieux ? FontWeights.SemiBold : FontWeights.Normal,
                                          VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(12, 0, 0, 0),
                                          ToolTip = vieux ? "Pilote de plus de 3 ans : une version plus récente existe peut-être." : "Pilote récent." };
            Grid.SetColumn(d, 1); g.Children.Add(d);
            if (hw != "")
            {
                Button b = PetitBouton("Catalogue", "Cherche une version plus récente de ce pilote dans le catalogue officiel Microsoft Update.");
                b.Click += (o, e) => Ouvrir(UrlCatalogue(hw));
                Grid.SetColumn(b, 2); g.Children.Add(b);
            }
            carte.Child = g;
            C<StackPanel>("spDrvList").Children.Add(carte);
            Apparaitre(carte);
        }

        // ------------------------------------------------ v1.9.4.1 : résumé de l'entretien de la semaine (bulle près de l'horloge)
        void ResumeEntretien()
        {
            try
            {
                string f = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "OptimiseurPC", "resume_entretien.txt");
                if (!File.Exists(f)) return;
                string[] r = File.ReadAllText(f).Trim().Split('|');
                if (r.Length < 4 || string.Compare(r[0], LireReglage("ResumeVu", ""), StringComparison.Ordinal) <= 0) return;
                EcrireReglage("ResumeVu", r[0]);
                double gagne = Nb(r[1]); int menaces, mauvais; int.TryParse(r[2], out menaces); int.TryParse(r[3], out mauvais);
                string texte = (gagne >= 104857600 ? Taille(gagne) + " " + T("libérés") : T("PC déjà propre"))
                             + "  •  " + (menaces == 0 ? T("aucune menace") : menaces + " " + T("menace(s) bloquée(s)"))
                             + "  •  " + (mauvais == 0 ? T("disques en bon état") : T("un disque à surveiller !"))
                             + "  •  " + T("logiciels et antivirus à jour");
                Bulle(T("Entretien de la semaine"), texte);
            }
            catch { }
        }

        // ------------------------------------------------ v1.9.4.1 : mode Jeu automatique
        DispatcherTimer minuterieJeu;
        bool modeJeuActif, jeuAutoActif;
        DateTime dernierJeuVu = DateTime.MinValue;
        static readonly string[] DossiersJeux = { "\\steamapps\\common\\", "\\epic games\\", "\\gog galaxy\\games\\", "\\gog games\\", "\\ea games\\", "\\origin games\\",
                                                  "\\ubisoft game launcher\\games\\", "\\riot games\\", "\\xboxgames\\", "\\battlestate games\\", "\\rockstar games\\" };
        static readonly string[] PasDesJeux = { "\\epic games\\launcher\\", "\\riot client\\", "\\steamapps\\common\\steamworks shared\\", "\\steamapps\\common\\steam controller configs\\",
                                                "\\rockstar games\\launcher\\", "\\rockstar games\\social club\\", "crashhandler", "crashreport", "launcher", "redist", "setup", "installer", "unitycrashhandler", "easyanticheat", "battleye" };

        void DemarrerJeuAuto()
        {
            CheckBox c = C<CheckBox>("chkJeuAuto");
            c.IsChecked = LireReglage("JeuAuto", "1") == "1";
            c.Checked += (o, e) => EcrireReglage("JeuAuto", "1");
            c.Unchecked += (o, e) => EcrireReglage("JeuAuto", "0");
            minuterieJeu = new DispatcherTimer { Interval = TimeSpan.FromSeconds(20) };
            minuterieJeu.Tick += async (o, e) => await VerifierJeu();
            minuterieJeu.Start();
        }

        static string JeuEnCours()
        {
            try
            {
                using (ManagementObjectSearcher q = new ManagementObjectSearcher("SELECT ExecutablePath FROM Win32_Process"))
                    foreach (ManagementObject mo in q.Get())
                    {
                        string ch = mo["ExecutablePath"] as string;
                        if (string.IsNullOrEmpty(ch)) continue;
                        string l = ch.ToLowerInvariant();
                        bool jeu = false;
                        foreach (string d in DossiersJeux) if (l.Contains(d)) { jeu = true; break; }
                        if (!jeu) continue;
                        foreach (string x in PasDesJeux) if (l.Contains(x)) { jeu = false; break; }
                        if (!jeu) continue;
                        string nom = "";
                        try { nom = FileVersionInfo.GetVersionInfo(ch).ProductName; } catch { }
                        return string.IsNullOrWhiteSpace(nom) ? Path.GetFileNameWithoutExtension(ch) : nom.Trim();
                    }
            }
            catch { }
            return null;
        }

        async Task VerifierJeu()
        {
            if (LireReglage("JeuAuto", "1") != "1") return;
            string jeu = await Task.Run(() => JeuEnCours());
            if (jeu != null)
            {
                dernierJeuVu = DateTime.Now;
                if (!modeJeuActif && !occupe)
                {
                    jeuAutoActif = true;
                    Log(""); Log("▶ " + T("Jeu détecté") + " : " + jeu);
                    await Lancer("ModeJeu", "on");
                    Bulle(T("Mode Jeu activé"), jeu + " — " + T("toute la puissance du PC pour ton jeu."));
                }
            }
            else if (jeuAutoActif && modeJeuActif && (DateTime.Now - dernierJeuVu).TotalSeconds > 60)
            {
                jeuAutoActif = false;
                await Lancer("ModeJeu", "off");
                Bulle(T("Mode Jeu désactivé"), T("Le jeu est fermé : tout est revenu à la normale."));
            }
        }

        void EtatJeu(bool actif)
        {
            modeJeuActif = actif;
            TextBlock t = C<TextBlock>("txtGameState");
            t.Text = actif ? "ACTIVÉ — bon jeu !" : "Désactivé";
            t.Foreground = actif ? Brush("#2FB574") : Brush("#9A9AB0");
            System.Windows.Shapes.Ellipse r = C<System.Windows.Shapes.Ellipse>("gameRing");
            r.Stroke = actif ? Brush("#2FB574") : Brush("#44445A");
            if (actif)
            {
                DropShadowEffect lueur = new DropShadowEffect { Color = Color.FromRgb(0x2F, 0xB5, 0x74), ShadowDepth = 0, BlurRadius = 20, Opacity = 0.9 };
                r.Effect = lueur;
                lueur.BeginAnimation(DropShadowEffect.BlurRadiusProperty, new DoubleAnimation(10, 35, TimeSpan.FromSeconds(1)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever });
            }
            else r.Effect = null;
            C<Button>("btnGameOn").Visibility = actif ? Visibility.Collapsed : Visibility.Visible;
            C<Button>("btnGameOff").Visibility = actif ? Visibility.Visible : Visibility.Collapsed;
        }

        void AjouterGroupeSys(string titre)
        {
            Border carte = new Border { Style = (Style)Win.FindResource("CardB") };
            StackPanel sp = new StackPanel();
            sp.Children.Add(new TextBlock { Text = titre, Style = (Style)Win.FindResource("H2") });
            carte.Child = sp;
            grilleSys = sp;
            C<StackPanel>("spSys").Children.Add(carte);
            Apparaitre(carte);
            fiche.AppendLine().AppendLine("== " + titre + " ==");
        }

        void AjouterLigneSys(string cle, string val)
        {
            if (grilleSys == null) AjouterGroupeSys("Informations");
            Grid g = new Grid { Margin = new Thickness(0, 3, 0, 3) };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(190) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.Children.Add(new TextBlock { Text = cle, Foreground = Brush("#9A9AB0"), TextWrapping = TextWrapping.Wrap });
            TextBox v = new TextBox { Text = val, IsReadOnly = true, BorderThickness = new Thickness(0), Background = Brushes.Transparent, Foreground = Brush("White"), TextWrapping = TextWrapping.Wrap, ToolTip = "Tu peux sélectionner ce texte pour le copier." };
            Grid.SetColumn(v, 1);
            g.Children.Add(v);
            grilleSys.Children.Add(g);
            fiche.AppendLine(cle + " : " + val);
        }

        // ===================================================== v1.4 : boîte à outils
        Dictionary<string, string[]> outils = new Dictionary<string, string[]>();

        // Lance un outil intégré s'il est présent ; renvoie false sinon (on garde alors l'ancien comportement)
        bool LancerOutil(string id)
        {
            string[] o;
            if (!outils.TryGetValue(id, out o) || !File.Exists(o[0])) return false;
            try
            {
                ProcessStartInfo psi = o[1] == "ps1"
                    ? new ProcessStartInfo("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -File \"" + o[0] + "\"")
                    : new ProcessStartInfo(o[0]);
                psi.UseShellExecute = true;
                psi.WorkingDirectory = Path.GetDirectoryName(o[0]);
                Process.Start(psi);
                Log(o[2] + " (intégré à l'Optimiseur) lancé.");
                return true;
            }
            catch (Exception ex) { Log("Impossible de lancer " + o[2] + " : " + ex.Message); return false; }
        }

        async Task ListerOutils()
        {
            outils.Clear();
            C<StackPanel>("spTools").Children.Clear();
            await Executer("Boîte à outils", false, new Etape("OutilsListe", null, "Lecture de la boîte à outils"));
        }

        void AjouterOutil(string[] p)
        {
            // OUTIL | id | nom | version | description | licence | chemin complet | type | source
            string nom = p[2], version = p[3], desc = p[4], licence = p[5], chemin = p[6], type = p[7], source = p.Length > 8 ? p[8] : "";
            outils[p[1]] = new string[] { chemin, type, nom };
            Border carte = new Border { Style = (Style)Win.FindResource("CardB") };
            Grid g = new Grid();
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            StackPanel t = new StackPanel();
            StackPanel titre = new StackPanel { Orientation = Orientation.Horizontal };
            titre.Children.Add(new TextBlock { Text = nom, FontSize = 16, FontWeight = FontWeights.SemiBold, Foreground = Brush("White") });
            titre.Children.Add(new Border { Background = Brush("#2A2A48"), CornerRadius = new CornerRadius(6), Padding = new Thickness(8, 2, 8, 2), Margin = new Thickness(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center,
                                            Child = new TextBlock { Text = version, FontSize = 11.5, Foreground = Brush("#9AB8FF") } });
            t.Children.Add(titre);
            t.Children.Add(new TextBlock { Text = desc, TextWrapping = TextWrapping.Wrap, Foreground = Brush("#C8C8D8"), Margin = new Thickness(0, 6, 0, 4) });
            t.Children.Add(new TextBlock { Text = "Logiciel libre — licence " + (licence == "" ? "voir le projet" : licence), FontSize = 12, Foreground = Brush("#8A8AA0") });
            g.Children.Add(t);
            StackPanel bs = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            Button lancer = new Button { Content = "Lancer", Style = (Style)Win.FindResource("BtnGo"), Margin = new Thickness(16, 0, 8, 0), ToolTip = "Ouvre " + nom + "." };
            lancer.Click += (o, e) =>
            {
                try
                {
                    ProcessStartInfo psi = type == "ps1"
                        ? new ProcessStartInfo("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -File \"" + chemin + "\"")
                        : new ProcessStartInfo(chemin);
                    psi.UseShellExecute = true;
                    psi.WorkingDirectory = Path.GetDirectoryName(chemin);
                    Process.Start(psi);
                    Log(nom + " lancé.");
                }
                catch (Exception ex) { Log("Impossible de lancer " + nom + " : " + ex.Message + " (Windows l'a peut-être bloqué : voir le raccourci « Contrôle intelligent des applications »)."); }
            };
            bs.Children.Add(lancer);
            if (source != "")
            {
                Button src = new Button { Content = "Source", Style = (Style)Win.FindResource("Btn2"), Margin = new Thickness(0), ToolTip = "Ouvre la page officielle du projet sur GitHub (code source de cette version)." };
                src.Click += (o, e) => Ouvrir(source);
                bs.Children.Add(src);
            }
            Grid.SetColumn(bs, 1);
            g.Children.Add(bs);
            carte.Child = g;
            C<StackPanel>("spTools").Children.Add(carte);
            Apparaitre(carte);
        }

        // ===================================================== v1.5 : antivirus et clé USB
        string avAutre = "";
        int menacesActives = 0;

        async Task EtatAntivirus()
        {
            avAutre = "";
            await Executer("Antivirus", false, new Etape("DefenderEtat", null, "État de l'antivirus"));
        }

        async Task AnalyseDefender(string cible, string libelle)
        {
            if (cible != null) await Executer("Antivirus", false, new Etape("DefenderScan", cible, libelle));
            C<StackPanel>("spThreats").Children.Clear(); menacesActives = 0;
            await Executer("Antivirus", false, new Etape("DefenderMenaces", null, "Liste des menaces"));
            await EtatAntivirus();
        }

        void EtatAv(string[] p)
        {
            // AV | mode | tempsReel | dateSignatures | derniereAnalyse
            TextBlock t = C<TextBlock>("txtAvEtat");
            bool actif = p[1] == "Normal";
            if (p[1] == "absent") { t.Text = "Microsoft Defender n'est pas disponible sur ce PC" + (avAutre != "" ? " — antivirus installé : " + avAutre : "") + ". Utilise ClamAV ci-dessous pour un avis."; t.Foreground = Brush("#FFB040"); }
            else if (!actif) { t.Text = "Defender est en retrait (« " + p[1] + " »)" + (avAutre != "" ? " : c'est " + avAutre + " qui protège ce PC" : "") + ". Ses analyses peuvent ne pas fonctionner ; utilise ton antivirus principal ou ClamAV."; t.Foreground = Brush("#FFB040"); }
            else
            {
                t.Text = "Protection " + (p[2] == "1" ? "en temps réel ACTIVE" : "en temps réel DÉSACTIVÉE") + "  •  signatures du " + p[3] + (p[4] != "" ? "  •  dernière analyse rapide le " + p[4] : "");
                t.Foreground = p[2] == "1" ? Brush("#2FB574") : Brush("#FF5A5A");
            }
            bool ok = p[1] != "absent";
            foreach (string b in new string[] { "btnAvMaj", "btnAvQuick", "btnAvFull", "btnAvFolder", "btnAvRenforcer" }) C<Button>(b).Opacity = ok ? 1 : 0.5;
            C<Border>("bdAvAutre").Visibility = avAutre != "" ? Visibility.Visible : Visibility.Collapsed;
            C<TextBlock>("txtAvAutre").Text = "Antivirus installé : " + avAutre + ".\n\nMicrosoft Defender est gratuit, déjà dans Windows, et l'Optimiseur le met à jour tout seul. Les antivirus payants ou « d'essai » préinstallés (McAfee, Norton…) ralentissent souvent le PC et réclament un abonnement. Ce bouton les désinstalle ; après le redémarrage, Defender reprend la main en protection maximale.";
        }

        void AjouterMenace(string[] p)
        {
            // MENACE | nom | gravité | fichiers | état | date
            bool active = p[4] == "détectée" || p[4] == "à traiter" || p[4] == "autorisée";
            if (active) menacesActives++;
            Border carte = Carte(active ? "#FF5A5A" : "#2FB574");
            StackPanel s = new StackPanel();
            s.Children.Add(new TextBlock { Text = p[1] + "  —  " + p[4], FontWeight = FontWeights.SemiBold, Foreground = Brush("White"), TextWrapping = TextWrapping.Wrap });
            s.Children.Add(new TextBlock { Text = p[5] + "  •  " + p[3], FontSize = 12, Foreground = Brush("#9A9AB0"), TextWrapping = TextWrapping.Wrap });
            carte.Child = s;
            C<StackPanel>("spThreats").Children.Add(carte);
            Apparaitre(carte);
        }


        // ------------------------------------------------ langues (10 langues, français en premier)
        static readonly string[] CodesLangues = { "fr", "en", "es", "de", "it", "pt", "nl", "pl", "ru", "ar" };
        static readonly string[] NomsLangues = { "Français", "English", "Español", "Deutsch", "Italiano", "Português", "Nederlands", "Polski", "Русский", "العربية" };
        Dictionary<string, string> trad = new Dictionary<string, string>();
        Dictionary<DependencyObject, string[]> originaux = new Dictionary<DependencyObject, string[]>();
        string langue = "fr";

        static string[] LireRessourceLignes(string nom)
        {
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream(nom))
            {
                if (s == null) return new string[0];
                using (StreamReader r = new StreamReader(s, Encoding.UTF8)) return r.ReadToEnd().Replace("\r", "").Split('\n');
            }
        }

        void InitLangues()
        {
            string code = LireReglage("Langue", "");
            if (code == "")
            {
                string sys = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;
                code = Array.IndexOf(CodesLangues, sys) >= 0 ? sys : "fr";
            }
            ComboBox cb = C<ComboBox>("cbLangue");
            for (int i = 0; i < CodesLangues.Length; i++) cb.Items.Add(new ComboBoxItem { Content = NomsLangues[i], Tag = CodesLangues[i] });
            int idx = Array.IndexOf(CodesLangues, code); if (idx < 0) idx = 0;
            cb.SelectedIndex = idx;
            ChargerLangue(CodesLangues[idx]);
            cb.SelectionChanged += (o, e) =>
            {
                ComboBoxItem it = cb.SelectedItem as ComboBoxItem;
                if (it == null) return;
                EcrireReglage("Langue", (string)it.Tag);
                ChargerLangue((string)it.Tag);
            };
        }

        void ChargerLangue(string code)
        {
            langue = code;
            trad.Clear();
            if (code != "fr")
            {
                string[] fr = LireRessourceLignes("lang_fr.txt");
                Dictionary<int, string> frIdx = new Dictionary<int, string>();
                foreach (string l in fr) { int t = l.IndexOf('\t'); int n; if (t > 0 && int.TryParse(l.Substring(0, t), out n)) frIdx[n] = l.Substring(t + 1).Replace("\\n", "\n"); }
                foreach (string l in LireRessourceLignes("lang_" + code + ".txt"))
                {
                    int t = l.IndexOf('\t'); int n;
                    if (t > 0 && int.TryParse(l.Substring(0, t), out n) && frIdx.ContainsKey(n)) trad[frIdx[n]] = l.Substring(t + 1).Replace("\\n", "\n");
                }
            }
            Traduire(Win);
            Win.FlowDirection = code == "ar" ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;
            Win.Language = System.Windows.Markup.XmlLanguage.GetLanguage(code);
            AfficherVersion();
        }

        // Le numéro affiché en bas à gauche vient toujours de VersionApp (jamais écrit en dur)
        void AfficherVersion()
        {
            TextBlock tv = Win.FindName("txtVersion") as TextBlock;
            if (tv != null) tv.Text = System.Text.RegularExpressions.Regex.Replace(tv.Text, @"v\d+(\.\d+)*", "v" + VersionApp);
        }

        public string T(string fr)
        {
            string v;
            return fr != null && trad.TryGetValue(fr, out v) ? v : fr;
        }

        void Traduire(DependencyObject o)
        {
            if (o == null || o == C<ComboBox>("cbLangue")) return;
            string[] orig;
            if (!originaux.TryGetValue(o, out orig))
            {
                orig = new string[3];
                TextBlock tb0 = o as TextBlock; if (tb0 != null && tb0.Inlines.Count <= 1) orig[0] = tb0.Text;
                ContentControl cc0 = o as ContentControl; if (cc0 != null) orig[1] = cc0.Content as string;
                FrameworkElement fe0 = o as FrameworkElement; if (fe0 != null) orig[2] = fe0.ToolTip as string;
                originaux[o] = orig;
            }
            TextBlock tb = o as TextBlock;
            if (tb != null && !string.IsNullOrEmpty(orig[0]) && (tb.Text == orig[0] || dejaTraduits.Contains(tb.Text))) { tb.Text = T(orig[0]); dejaTraduits.Add(tb.Text); }
            ContentControl cc = o as ContentControl;
            if (cc != null && orig[1] != null && cc.Content is string && ((string)cc.Content == orig[1] || dejaTraduits.Contains((string)cc.Content))) { cc.Content = T(orig[1]); dejaTraduits.Add((string)cc.Content); }
            FrameworkElement fe = o as FrameworkElement; if (fe != null && orig[2] != null) fe.ToolTip = T(orig[2]);
            foreach (object enf in LogicalTreeHelper.GetChildren(o)) { DependencyObject d = enf as DependencyObject; if (d != null) Traduire(d); }
        }

        HashSet<string> dejaTraduits = new HashSet<string>();

        // ------------------------------------------------ clé USB de secours (détection automatique)
        DispatcherTimer usbTimer;
        string usbSig = null;
        bool cleEnCours;
        List<string[]> usbListe = new List<string[]>();

        void DemarrerDetectionUsb()
        {
            usbTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
            usbTimer.Tick += async (o, e) => await DetecterUsb();
            usbTimer.Start();
        }

        async Task DetecterUsb()
        {
            if (!Win.IsVisible || cleEnCours) return;
            List<string[]> l = await Task.Run(() =>
            {
                List<string[]> r = new List<string[]>();
                try
                {
                    using (ManagementObjectSearcher ms = new ManagementObjectSearcher("SELECT Index, Model, Size FROM Win32_DiskDrive WHERE InterfaceType='USB'"))
                        foreach (ManagementObject o in ms.Get())
                        {
                            object sz = o["Size"];
                            if (sz == null) continue;
                            double d = Convert.ToDouble(sz);
                            if (d < 900000000) continue;
                            r.Add(new string[] { Convert.ToString(o["Index"]), Convert.ToString(o["Model"]).Replace(" USB Device", ""), d.ToString(CultureInfo.InvariantCulture) });
                        }
                }
                catch { }
                return r;
            });
            StringBuilder sig = new StringBuilder();
            foreach (string[] u in l) sig.Append(u[0]).Append(':').Append(u[2]).Append(';');
            if (sig.ToString() == usbSig) return;
            usbSig = sig.ToString();
            usbListe = l;
            ComboBox cb = C<ComboBox>("cbUsb");
            cb.Items.Clear();
            foreach (string[] u in l) cb.Items.Add(new ComboBoxItem { Content = u[1] + " — " + Taille(Nb(u[2])), Tag = u });
            if (cb.Items.Count > 0) cb.SelectedIndex = 0;
            cb.Visibility = l.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
            TextBlock etat = C<TextBlock>("txtUsbEtat"), detail = C<TextBlock>("txtUsbDetail"), ico = C<TextBlock>("icoUsb");
            if (l.Count == 0)
            {
                etat.Text = "Branche une clé USB…"; detail.Text = "Elle sera détectée automatiquement."; ico.Foreground = Brush("#9A9AB0");
            }
            else
            {
                etat.Text = l.Count == 1 ? "Clé détectée : " + l[0][1] : l.Count + " clés détectées : choisis-en une ci-dessous";
                detail.Text = l.Count == 1 ? Taille(Nb(l[0][2])) + " — prête à être préparée" : "";
                ico.Foreground = Brush("#2FB574");
            }
            MajBoutonsCle();
        }

        string[] CleChoisie()
        {
            ComboBoxItem it = C<ComboBox>("cbUsb").SelectedItem as ComboBoxItem;
            return it == null ? null : (string[])it.Tag;
        }

        void MajBoutonsCle()
        {
            if (C<Button>("btnKeyAv") == null) return;
            string[] u = CleChoisie();
            bool libre = !occupe && u != null;
            C<Button>("btnKeyAv").IsEnabled = libre && Nb(u[2]) >= 900000000;
            C<Button>("btnKeyClone").IsEnabled = libre && Nb(u[2]) >= 3500000000;
            if (u != null && Nb(u[2]) < 3500000000 && !occupe) C<TextBlock>("txtUsbDetail").Text = Taille(Nb(u[2])) + " — assez pour la clé Antivirus (il faut 4 Go pour le clonage)";
        }

        async Task FaireCle(string mode)
        {
            string[] u = CleChoisie();
            if (u == null) return;
            string quoi = mode == "av" ? "l'ANTIVIRUS de secours" : "RESCUEZILLA (clonage et sauvegarde)";
            if (MessageBox.Show(Win, "La clé « " + u[1] + " » (" + Taille(Nb(u[2])) + ") va être EFFACÉE puis préparée avec " + quoi + ".\n\nTout ce qu'elle contient sera perdu. On y va ?",
                "Clé de secours", MessageBoxButton.YesNo, MessageBoxImage.Warning) != MessageBoxResult.Yes) return;
            cleEnCours = true;
            ProgressBar pk = C<ProgressBar>("pbKey"); pk.Value = 0; pk.Visibility = Visibility.Visible;
            C<TextBlock>("txtKeyEtape").Text = "Préparation...";
            try { await Executer("Clé de secours", false, new Etape("CleSecours", u[0] + "|" + mode, "Préparation de la clé de secours")); }
            finally { cleEnCours = false; usbSig = null; }
        }

        void FinCle(bool ok, string info)
        {
            if (ok)
            {
                C<TextBlock>("txtKeyEtape").Text = "Clé prête ! Tu peux la retirer.";
                MessageBox.Show(Win, "La clé est prête ✔\n\nTu peux la retirer.\n\nPour l'utiliser : branche-la sur le PC à dépanner, allume-le et appuie plusieurs fois sur la touche du menu de démarrage (F12, F11, F9, F8 ou Échap selon la marque), puis choisis la clé USB." +
                    (info == "av" ? "\n\nL'antivirus analyse alors tous les disques. Si le PC refuse de démarrer sur la clé, désactive le « Secure Boot » dans le BIOS le temps du nettoyage." : "\n\nRescuezilla s'ouvre : choisis « Cloner », « Sauvegarder » ou « Restaurer »."),
                    "Clé de secours", MessageBoxButton.OK, MessageBoxImage.Information);
            }
            else C<TextBlock>("txtKeyEtape").Text = "Échec : " + info + ". Essaie une autre clé ou un autre port USB.";
        }

        // ------------------------------------------------ aide à distance (RustDesk intégré)
        async Task DemanderAide(bool fenetre)
        {
            C<Border>("bdRdRepare").Visibility = Visibility.Collapsed;
            C<Border>("bdRdAide").Visibility = Visibility.Visible;
            C<TextBlock>("txtRdId").Text = "…"; C<TextBlock>("txtRdPw").Text = "…";
            C<TextBlock>("txtRdInfo").Text = "Préparation des codes (10 secondes)...";
            if (occupe)
            {
                // une autre opération tourne : on prépare l'aide quand même, en parallèle
                Log("▶ Préparation de l'aide à distance");
                try { await Lancer("AideDemarrer", null); } catch (Exception ex) { Log("Erreur : " + ex.Message); }
            }
            else await Executer("Aide à distance", false, new Etape("AideDemarrer", null, "Préparation de l'aide à distance"));
            if (fenetre && C<TextBlock>("txtRdId").Text != "…")
                MessageBox.Show(Win, "Lis ces deux codes à la personne qui t'aide :\n\nIDENTIFIANT :   " + C<TextBlock>("txtRdId").Text + "\nMOT DE PASSE :   " + C<TextBlock>("txtRdPw").Text +
                    "\n\nNe les donne jamais à quelqu'un qui t'a appelé sans que tu l'aies demandé.\nPour couper l'accès : page Dépannage, « Terminer l'aide ».", "Me faire aider", MessageBoxButton.OK, MessageBoxImage.Information);
        }

        void ResultatAide(string[] p)
        {
            if (p[1] == "ok")
            {
                C<TextBlock>("txtRdId").Text = p[2];
                C<TextBlock>("txtRdPw").Text = p[3];
                C<TextBlock>("txtRdInfo").Text = "Quand la personne se connecte, tu vois tout ce qu'elle fait. Tu peux couper à tout moment avec le bouton ci-dessous.";
            }
            else C<TextBlock>("txtRdInfo").Text = p.Length > 2 ? p[2] : "RustDesk n'a pas pu démarrer.";
        }

        // ------------------------------------------------ assistant de mise à jour automatique
        DispatcherTimer majTimer;
        bool majEnCours, majVisible;
        string[] majEnAttente;

        void DemarrerAssistantMaj()
        {
            C<CheckBox>("chkMajAuto").IsChecked = LireReglage("MajAuto", "1") == "1";
            majTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(90) };
            majTimer.Tick += async (o, e) =>
            {
                if (occupe || majEnCours) return;   // réessai au prochain tick au lieu de sauter 3 heures
                majTimer.Interval = TimeSpan.FromHours(3);
                await AssistantMaj(false, false);
            };
            majTimer.Start();
        }

        async Task AssistantMaj(bool forcer, bool visible)
        {
            if (occupe || majEnCours) return;
            bool auto = forcer || C<CheckBox>("chkMajAuto").IsChecked == true;
            DateTime jour = DateTime.MinValue, semaine = DateTime.MinValue;
            DateTime.TryParse(LireReglage("MajJour", ""), CultureInfo.InvariantCulture, DateTimeStyles.None, out jour);
            DateTime.TryParse(LireReglage("MajSemaine", ""), CultureInfo.InvariantCulture, DateTimeStyles.None, out semaine);
            List<Etape> l = new List<Etape>();
            if (auto && (forcer || (DateTime.Now - jour).TotalHours >= 20))
            {
                l.Add(new Etape("MajLogiciel", VersionApp, "Recherche d'une nouvelle version de l'Optimiseur"));
                l.Add(new Etape("MajSignatures", null, "Signatures antivirus"));
            }
            if (auto && (forcer || (DateTime.Now - semaine).TotalDays >= 7)) l.Add(new Etape("MajOutils", null, "Outils intégrés (dépôts officiels)"));
            if (LireReglage("ProtegerApresRedemarrage", "0") == "1") { l.Insert(0, new Etape("ProtectionActiver", null, "Protection maximale de Defender")); EcrireReglage("ProtegerApresRedemarrage", "0"); }
            if (l.Count == 0) return;
            C<TextBlock>("txtMaj").Text = "Vérification des mises à jour en cours...";
            majEnCours = true; majVisible = visible;
            try
            {
                if (visible) await Executer("Mises à jour", false, l.ToArray());
                else
                {
                    // en arrière-plan : sans bloquer les boutons
                    foreach (Etape e in l) { Log("▶ " + e.Libelle + " (assistant de mise à jour)"); await Lancer(e.Action, e.Arg); }
                }
            }
            catch (Exception ex) { Log("Assistant de mise à jour : " + ex.Message); }
            finally { majEnCours = false; majVisible = false; }
            EcrireReglage("MajJour", DateTime.Now.ToString("s", CultureInfo.InvariantCulture));
            if (l.Exists(x => x.Action == "MajOutils")) EcrireReglage("MajSemaine", DateTime.Now.ToString("s", CultureInfo.InvariantCulture));
            if (C<TextBlock>("txtMaj").Text.StartsWith("Vérification")) C<TextBlock>("txtMaj").Text = "Dernière vérification : " + DateTime.Now.ToString("dd/MM/yyyy HH:mm") + " — tout est à jour.";
        }

        void ResultatMaj(string[] p)
        {
            TextBlock t = C<TextBlock>("txtMaj");
            if (p[1] == "ajour") t.Text = "Optimiseur à jour (v" + VersionApp + ").";
            else if (p[1] == "aucune") { t.Text = "Dernière vérification : " + DateTime.Now.ToString("dd/MM/yyyy HH:mm") + " (" + (p.Length > 2 ? p[2] : "") + ")."; }
            else if (p[1] == "prete" && p.Length > 3) AppliquerMaj(p[2], p[3], p.Length > 4 ? p[4] : "");
        }

        void AppliquerMaj(string version, string fichier, string notes = "")
        {
            if (occupe && !majVisible)
            {
                // une opération lancée par l'utilisateur est en cours (partition, clé USB...) : on ne quitte pas au milieu
                if (majEnAttente == null) Log("Nouvelle version " + version + " prête : installation dès la fin de l'opération en cours.");
                majEnAttente = new string[] { version, fichier, notes };
                return;
            }
            try
            {
                string exe = Process.GetCurrentProcess().MainModule.FileName;
                string ancien = exe + ".ancien";
                try { if (File.Exists(ancien)) File.Delete(ancien); } catch { ancien = exe + "." + DateTime.Now.Ticks + ".ancien"; }
                File.Move(exe, ancien);
                try { File.Move(fichier, exe); }
                catch { try { File.Move(ancien, exe); } catch { } throw; }
                Log("Nouvelle version " + version + " installée : redémarrage de l'Optimiseur.");
                // L'explication de la mise à jour est gardée pour l'écran « Quoi de neuf ? »
                EcrireReglage("NotesMaj", notes ?? ""); EcrireReglage("NotesMajVersion", version);
                string resume = string.IsNullOrWhiteSpace(notes) ? T("Il redémarre tout seul.") : notes.Replace("\\n", " • ");
                if (resume.Length > 200) resume = resume.Substring(0, 197) + "…";
                Bulle(T("Optimiseur PC mis à jour") + " (v" + version + ")", resume);
                Process.Start(new ProcessStartInfo(exe, Win.IsVisible ? "/apresmaj" : "/apresmaj /reduit") { UseShellExecute = true });
                Quitter();
            }
            catch (Exception ex) { Log("Mise à jour impossible : " + ex.Message); }
        }

        static string LireReglage(string nom, string defaut)
        {
            try
            {
                using (Microsoft.Win32.RegistryKey k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\OptimiseurPC"))
                    if (k != null) { object v = k.GetValue(nom); if (v != null) return v.ToString(); }
            }
            catch { }
            return defaut;
        }

        static void EcrireReglage(string nom, string valeur)
        {
            try { using (Microsoft.Win32.RegistryKey k = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(@"Software\OptimiseurPC")) k.SetValue(nom, valeur); } catch { }
        }

        // ------------------------------------------------ v1.9.4.1 : thème clair / sombre / comme Windows
        // Les couleurs de l'interface sont celles du thème sombre ; en thème clair, chacune est remplacée par sa version claire.
        public static bool Clair;
        static readonly Dictionary<string, string> PaletteClaire = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) {
            // fonds et bordures
            { "#111119", "#F3F3F7" }, { "#16161F", "#F6F6F9" }, { "#15151F", "#F6F6F9" }, { "#1B1B27", "#ECECF2" }, { "#1B1B28", "#FFFFFF" }, { "#1C1C2A", "#F4F4F8" },
            { "#0E0E15", "#FAFAFC" }, { "#22222F", "#F7F7FB" }, { "#26263A", "#EFEFF6" }, { "#22223A", "#EEF1F8" }, { "#23233A", "#E9E9F2" }, { "#2A2A48", "#DCE6FF" },
            { "#2A2A3C", "#E2E2EA" }, { "#2E2E48", "#E2E2EA" }, { "#33334A", "#E4E4EC" }, { "#44445A", "#C8C8D4" }, { "#26263C", "#E2E2EA" }, { "#1E2433", "#EEF3FF" },
            { "#1B2B22", "#E6F6EE" }, { "#2E2618", "#FFF4E0" }, { "#331B1B", "#FDE8E8" }, { "#3A1F24", "#FDE8E8" }, { "#2B2430", "#F5EEF8" }, { "#1E1E33", "#EEF1F8" },
            // textes
            { "White", "#1A1A24" }, { "#FFFFFF", "#1A1A24" }, { "#E6E6F0", "#22222C" }, { "#E8E8F0", "#1A1A24" }, { "#F0F0F8", "#1A1A24" }, { "#C8C8D8", "#3A3A4A" },
            { "#9A9AB0", "#5E5E70" }, { "#A8A8BC", "#5E5E70" }, { "#8A8AA0", "#5E5E70" }, { "#6A6A85", "#6A6A7A" }, { "#A8D8B0", "#2E5E3A" },
            { "#FFD0D0", "#A02020" }, { "#FF9A9A", "#C03030" }, { "#FF7A7A", "#C83A3A" }, { "#FF8A8A", "#C83A3A" }, { "#F0D8B0", "#7A5200" }, { "#F0C8C8", "#8A2A2A" },
            { "#FFD27A", "#8A5A00" }, { "#9AB8FF", "#2F5FD0" },
            // couleurs vives : un peu plus foncées pour rester lisibles sur fond blanc
            { "#FFB040", "#C27400" }, { "#2FB574", "#1E8A55" }, { "#4F8CFF", "#2F6FEB" }, { "#FF5A5A", "#D93636" }, { "#8A6FD8", "#6F55C2" }
        };

        static bool WindowsEnClair()
        {
            try { using (Microsoft.Win32.RegistryKey k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize")) return k != null && Convert.ToInt32(k.GetValue("AppsUseLightTheme", 0)) == 1; }
            catch { return false; }
        }

        static string Couleur(string c) { string v; return Clair && c != null && PaletteClaire.TryGetValue(c, out v) ? v : c; }

        static string XamlAuTheme(string xaml)
        {
            if (!Clair) return xaml;
            return System.Text.RegularExpressions.Regex.Replace(xaml, "\"(#[0-9A-Fa-f]{6}|White)\"", m => "\"" + Couleur(m.Groups[1].Value) + "\"");
        }

        static SolidColorBrush Brush(string hex) { return (SolidColorBrush)new BrushConverter().ConvertFromString(Couleur(hex)); }

        // ------------------------------------------------------ actions groupées
        async Task AvecMesureEspace(TextBlock cible, string titre, List<Etape> l)
        {
            cibleResultatLibre = cible;
            if (cible != null) cible.Text = "";
            phaseLibre = 1;
            l.Insert(0, new Etape("EspaceLibre", null, "Mesure de l'espace libre"));
            l.Add(new Etape("EspaceLibre", null, "Mesure de l'espace libéré"));
            await Executer(titre, true, l.ToArray());
            phaseLibre = 0;
        }

        async Task ToutOptimiser()
        {
            string msg = "« Tout optimiser » va enchaîner, après un point de restauration :\n\n" +
                         "• Nettoyage : fichiers temporaires, nettoyage Windows, cache Windows Update\n" +
                         "• Performances : plan d'alimentation adapté, hibernation réduite, optimisation du disque\n" +
                         "• Réglages durables : Assistant Stockage, limites des caches et des rapports\n" +
                         "• Sécurité : blocage des PUP\n" +
                         "• Pilotes Windows Update et mise à jour des logiciels\n\n" +
                         "Ton dossier Téléchargements, tes documents et la corbeille ne sont pas touchés.\n" +
                         "Durée : 15 à 45 minutes. Continuer ?";
            if (!Confirmer(msg)) return;
            List<Etape> l = new List<Etape>
            {
                new Etape("Temp", null, "Fichiers temporaires"),
                new Etape("NettoyageWindows", null, "Nettoyage de disque Windows"),
                new Etape("CacheWU", null, "Cache Windows Update"),
                new Etape("PlanAlim", null, "Plan d'alimentation"),
                new Etape("Hibernation", "reduced", "Hibernation"),
                new Etape("Optimiser", null, "Optimisation du disque"),
                new Etape("AssistantStockage", null, "Assistant Stockage"),
                new Etape("LimiteDO", null, "Cache Delivery Optimization"),
                new Etape("LimiteWER", null, "Rapports d'erreurs"),
                new Etape("DefenderPUA", null, "Blocage des PUP"),
                new Etape("PilotesInstaller", null, "Pilotes Windows Update"),
                new Etape("LogicielsMaj", null, "Mise à jour des logiciels")
            };
            await AvecMesureEspace(null, "Optimisation complète", l);
            await Executer("Analyse", false, new Etape("Analyse", null, "Nouvelle analyse"));
            MessageBox.Show(Win, "Optimisation terminée.\nUn redémarrage est conseillé pour finir l'installation des pilotes et des réglages.", "Optimiseur PC", MessageBoxButton.OK, MessageBoxImage.Information);
        }
    }
}
