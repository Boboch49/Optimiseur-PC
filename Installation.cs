// Installateur de l'Optimiseur PC
// Créé par Cédric Boboch
// Le même programme sert d'installateur et de désinstalleur (argument /desinstaller).
using System;
using System.Collections.Generic;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Media;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Markup;
using Microsoft.Win32;
using System.IO.Compression;

[assembly: AssemblyTitle("Installation de l'Optimiseur PC")]
[assembly: AssemblyProduct("Optimiseur PC")]
[assembly: AssemblyCompany("Cédric Boboch")]
[assembly: AssemblyCopyright("© 2026 Cédric Boboch")]
[assembly: AssemblyDescription("Installation de l'Optimiseur PC - créé par Cédric Boboch")]
[assembly: AssemblyVersion("1.9.4.2")]
[assembly: AssemblyFileVersion("1.9.4.2")]

namespace InstallationOptimiseur
{
    public static class Programme
    {
        public const string Version = "1.9.4.2";
        public const string Nom = "Optimiseur PC";
        public const string CleDesinstall = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\OptimiseurPC";

        [STAThread]
        public static void Main(string[] args)
        {
            Application app = new Application();
            bool desinstaller = args.Length > 0 && args[0].Equals("/desinstaller", StringComparison.OrdinalIgnoreCase);
            Assistant a = new Assistant(desinstaller);
            // /auto : installation sans clic (tests, déploiement chez la famille)
            if (!desinstaller && Array.Exists(args, x => x.Equals("/auto", StringComparison.OrdinalIgnoreCase)))
                a.Win.Loaded += (o, e) => a.Win.Dispatcher.BeginInvoke(new Action(() => a.LancerAuto()), System.Windows.Threading.DispatcherPriority.ApplicationIdle);
            app.Run(a.Win);
        }
    }

    public class Assistant
    {
        public Window Win;
        bool desinstaller;
        TextBox txtDossier; CheckBox chkBureau, chkMenu, chkLancer, chkGarder, chkRaccSac, chkSac, chkAuto;
        Button btnAction; ProgressBar pb; TextBlock txtEtat;
        bool fini;

        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int val, int size);

        const string Xaml = @"
<Window xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml'
        Width='700' Height='820' ResizeMode='NoResize' WindowStartupLocation='CenterScreen' Background='#16161F'
        FontFamily='Segoe UI' FontSize='14' Foreground='#E6E6F0'>
  <Window.Resources>
    <Style TargetType='CheckBox'>
      <Setter Property='Foreground' Value='#E6E6F0'/><Setter Property='Margin' Value='0,6'/><Setter Property='Cursor' Value='Hand'/>
      <Setter Property='Template'><Setter.Value>
        <ControlTemplate TargetType='CheckBox'>
          <StackPanel Orientation='Horizontal' Background='Transparent'>
            <Border x:Name='t' Width='40' Height='21' CornerRadius='10.5' Background='#44445A'>
              <Ellipse x:Name='k' Width='15' Height='15' Fill='White' HorizontalAlignment='Left' Margin='3,0'/></Border>
            <ContentPresenter Margin='12,0,0,0' VerticalAlignment='Center'/>
          </StackPanel>
          <ControlTemplate.Triggers>
            <Trigger Property='IsChecked' Value='True'><Setter TargetName='t' Property='Background' Value='#4F8CFF'/><Setter TargetName='k' Property='HorizontalAlignment' Value='Right'/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key='Btn' TargetType='Button'>
      <Setter Property='Foreground' Value='White'/><Setter Property='Background' Value='#2FB574'/><Setter Property='FontWeight' Value='SemiBold'/>
      <Setter Property='Padding' Value='26,10'/><Setter Property='Cursor' Value='Hand'/>
      <Setter Property='Template'><Setter.Value>
        <ControlTemplate TargetType='Button'>
          <Border x:Name='b' CornerRadius='8' Background='{TemplateBinding Background}' Padding='{TemplateBinding Padding}'><ContentPresenter HorizontalAlignment='Center'/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property='IsMouseOver' Value='True'><Setter TargetName='b' Property='Opacity' Value='0.85'/></Trigger>
            <Trigger Property='IsEnabled' Value='False'><Setter TargetName='b' Property='Opacity' Value='0.4'/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key='Lien' TargetType='Button'>
      <Setter Property='Foreground' Value='#7FA8FF'/><Setter Property='Cursor' Value='Hand'/><Setter Property='FontSize' Value='12.5'/>
      <Setter Property='Template'><Setter.Value><ControlTemplate TargetType='Button'><ContentPresenter/></ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <Grid Margin='34,28'>
    <Grid.RowDefinitions><RowDefinition Height='Auto'/><RowDefinition Height='*'/><RowDefinition Height='Auto'/></Grid.RowDefinitions>
    <StackPanel Orientation='Horizontal'>
      <Border Width='52' Height='52' CornerRadius='12' Background='#4F8CFF'>
        <TextBlock Text='&#xE945;' FontFamily='Segoe MDL2 Assets' FontSize='26' Foreground='White' HorizontalAlignment='Center' VerticalAlignment='Center'/></Border>
      <StackPanel Margin='16,0,0,0' VerticalAlignment='Center'>
        <TextBlock x:Name='titre' FontSize='22' FontWeight='SemiBold' Foreground='White'/>
        <TextBlock x:Name='sous' Foreground='#9A9AB0'/>
      </StackPanel>
    </StackPanel>
    <ScrollViewer Grid.Row='1' Margin='0,24,0,0' VerticalScrollBarVisibility='Auto'>
    <StackPanel Margin='0,0,8,0'>
      <TextBlock x:Name='intro' TextWrapping='Wrap' Foreground='#C8C8D8' Margin='0,0,0,16'/>
      <StackPanel x:Name='zoneInstall'>
        <TextBlock Text='Dossier d&apos;installation' Foreground='#9A9AB0' FontSize='12.5'/>
        <TextBox x:Name='dossier' Margin='0,4,0,14' Padding='8,6' Background='#22222F' Foreground='White' BorderBrush='#33334A'
                 ToolTip='Où l&apos;Optimiseur sera installé. Laisse ce dossier si tu ne sais pas.'/>
        <CheckBox x:Name='bureau' IsChecked='True' Content='Créer un raccourci sur le Bureau' ToolTip='Une icône sur le Bureau pour lancer l&apos;Optimiseur.'/>
        <CheckBox x:Name='menu' IsChecked='True' Content='Ajouter au menu Démarrer' ToolTip='L&apos;Optimiseur apparaîtra dans la liste des applications du menu Démarrer.'/>
        <Border Background='#33261A' CornerRadius='10' Padding='16,12' Margin='0,10,0,8' BorderBrush='#FFB040' BorderThickness='2'>
          <StackPanel>
            <StackPanel Orientation='Horizontal' Margin='0,0,0,6'>
              <TextBlock Text='&#xE7BA;' FontFamily='Segoe MDL2 Assets' FontSize='20' Foreground='#FFB040' VerticalAlignment='Center'/>
              <TextBlock Text='IMPORTANT : si l&apos;Optimiseur ne se lance pas' FontSize='15' FontWeight='Bold' Foreground='#FFB040' Margin='10,0,0,0' VerticalAlignment='Center'/>
            </StackPanel>
            <TextBlock TextWrapping='Wrap' FontSize='13' Foreground='#F5E2C4' Margin='0,0,0,8'
                       Text='Windows 11 peut bloquer l&apos;Optimiseur avec le message « Le Contrôle intelligent des applications a bloqué une application potentiellement dangereuse » (car il n&apos;est pas signé numériquement). Dans ce cas, ouvre D&apos;ABORD le raccourci « Contrôle intelligent des applications » sur le Bureau, choisis 1 pour le désactiver, puis relance l&apos;Optimiseur.'/>
            <TextBlock x:Name='etatSac' FontSize='13' FontWeight='SemiBold' Margin='0,0,0,8'/>
            <CheckBox x:Name='raccSac' IsChecked='True' Content='Créer le raccourci « Contrôle intelligent des applications » sur le Bureau'
                      ToolTip='Petit outil pour désactiver ou réactiver cette protection de Windows 11. Il demande toujours une confirmation.'/>
            <StackPanel x:Name='zoneSac' Visibility='Collapsed'>
              <CheckBox x:Name='sac' IsChecked='True' Content='Le désactiver automatiquement pendant l&apos;installation (recommandé : sinon Windows bloque l&apos;Optimiseur)'
                        ToolTip='Réduit un peu la protection de Windows (l&apos;antivirus reste actif). Seulement avec l&apos;accord du propriétaire du PC. Réactivable avec le raccourci du Bureau.'/>
            </StackPanel>
          </StackPanel>
        </Border>
        <TextBlock Text='Outils à installer' Foreground='#9A9AB0' FontSize='12.5' Margin='0,12,0,4'/>
        <Border Background='#1C1C28' CornerRadius='8' Padding='12,8' BorderBrush='#33334A' BorderThickness='1' Margin='0,0,0,8'>
          <StackPanel>
            <DockPanel>
              <TextBlock x:Name='totalOutils' DockPanel.Dock='Right' Foreground='#FFD27A' FontWeight='SemiBold'/>
              <TextBlock Foreground='#C8C8D8' FontSize='12.5' TextWrapping='Wrap' Text='Coche ce que tu veux installer. Tout est validé d&apos;un coup avec le bouton Installer.'/>
            </DockPanel>
            <StackPanel Orientation='Horizontal' Margin='0,4,0,2'>
              <Button x:Name='toutCocher' Content='Tout cocher' Style='{StaticResource Lien}' Margin='0,0,14,0'/>
              <Button x:Name='toutDecocher' Content='Tout décocher' Style='{StaticResource Lien}'/>
            </StackPanel>
            <StackPanel x:Name='listeOutils'/>
            <CheckBox x:Name='mesDrivers' IsChecked='True' Content='Mes Drivers (TousLesDrivers.com) — téléchargé sur le site officiel, signature vérifiée (2 Mo, Internet nécessaire)'
                      ToolTip='Outil français de détection des pilotes. Il n&apos;est pas inclus dans le dossier (le site interdit sa reproduction) : l&apos;installateur le télécharge directement chez TousLesDrivers.com et vérifie qu&apos;il est authentique.'/>
          </StackPanel>
        </Border>
        <CheckBox x:Name='auto' IsChecked='True' Content='Démarrer avec Windows (réduit près de l&apos;horloge)'
                  ToolTip='L&apos;Optimiseur se lance tout seul 30 secondes après l&apos;ouverture de session, sans fenêtre et sans demande d&apos;autorisation. Modifiable ensuite dans Réglages durables.'/>
        <CheckBox x:Name='lancer' IsChecked='True' Content='Lancer l&apos;Optimiseur à la fin' ToolTip='Ouvre l&apos;Optimiseur dès que l&apos;installation est finie.'/>
      </StackPanel>
      <CheckBox x:Name='garder' IsChecked='True' Visibility='Collapsed' Content='Garder les journaux et les sauvegardes du registre'
                ToolTip='Les sauvegardes permettent d&apos;annuler des réglages faits par l&apos;Optimiseur. Garde-les si tu as un doute.'/>
    </StackPanel>
    </ScrollViewer>
    <StackPanel Grid.Row='2'>
      <ProgressBar x:Name='pb' Height='6' Maximum='100' Foreground='#4F8CFF' Background='#33334A' BorderThickness='0' Margin='0,0,0,10'/>
      <DockPanel>
        <Button x:Name='action' DockPanel.Dock='Right' Style='{StaticResource Btn}'/>
        <TextBlock x:Name='etat' VerticalAlignment='Center' Foreground='#9A9AB0' TextWrapping='Wrap' Margin='0,0,16,0'/>
      </DockPanel>
      <TextBlock Text='Optimiseur PC — créé par Cédric Boboch © 2026' FontSize='11.5' Foreground='#5A5A75' Margin='0,14,0,0'/>
    </StackPanel>
  </Grid>
</Window>";

        public void LancerAuto() { btnAction.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent)); }

        public Assistant(bool desinstaller)
        {
            this.desinstaller = desinstaller;
            Win = (Window)XamlReader.Parse(Xaml);
            Win.SourceInitialized += (o, e) => { try { int v = 1; DwmSetWindowAttribute(new WindowInteropHelper(Win).Handle, 20, ref v, 4); } catch { } };
            txtDossier = (TextBox)Win.FindName("dossier");
            chkBureau = (CheckBox)Win.FindName("bureau"); chkMenu = (CheckBox)Win.FindName("menu");
            chkLancer = (CheckBox)Win.FindName("lancer"); chkGarder = (CheckBox)Win.FindName("garder");
            chkRaccSac = (CheckBox)Win.FindName("raccSac"); chkSac = (CheckBox)Win.FindName("sac"); chkAuto = (CheckBox)Win.FindName("auto");
            int etatSac = EtatSac();
            TextBlock txtSac = (TextBlock)Win.FindName("etatSac");
            if (etatSac == 1 || etatSac == 2)
            {
                ((UIElement)Win.FindName("zoneSac")).Visibility = Visibility.Visible;
                txtSac.Text = etatSac == 1 ? "Sur ce PC : la protection est ACTIVÉE → l'Optimiseur sera probablement bloqué."
                                           : "Sur ce PC : la protection est en évaluation → l'Optimiseur risque d'être bloqué.";
                txtSac.Foreground = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(0xFF, 0x7A, 0x6A));
            }
            else
            {
                txtSac.Text = etatSac == 0 ? "Sur ce PC : la protection est désactivée → l'Optimiseur pourra se lancer."
                                           : "Sur ce PC : cette protection n'existe pas (Windows 10) → rien à faire.";
                txtSac.Foreground = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(0x2F, 0xB5, 0x74));
            }
            btnAction = (Button)Win.FindName("action"); pb = (ProgressBar)Win.FindName("pb"); txtEtat = (TextBlock)Win.FindName("etat");
            if (!desinstaller) ChargerListeOutils();

            string dossierInstalle = DossierInstalle();
            if (desinstaller)
            {
                Win.Title = "Désinstallation de l'Optimiseur PC";
                ((TextBlock)Win.FindName("titre")).Text = "Désinstaller l'Optimiseur PC";
                ((TextBlock)Win.FindName("sous")).Text = "Version " + Programme.Version;
                ((TextBlock)Win.FindName("intro")).Text = "L'Optimiseur va être supprimé de ce PC, avec ses raccourcis. Les réglages déjà appliqués à Windows restent en place : pour les annuler, utilise d'abord les boutons « Rétablir » de l'Optimiseur.";
                ((UIElement)Win.FindName("zoneInstall")).Visibility = Visibility.Collapsed;
                chkGarder.Visibility = Visibility.Visible;
                btnAction.Content = "Désinstaller";
                btnAction.Background = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(0xE0, 0x4F, 0x4F));
                btnAction.Click += async (o, e) => { if (fini) { Win.Close(); return; } await Desinstaller(dossierInstalle ?? Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location)); };
            }
            else
            {
                Win.Title = "Installation de l'Optimiseur PC";
                ((TextBlock)Win.FindName("titre")).Text = "Optimiseur PC " + Programme.Version;
                ((TextBlock)Win.FindName("sous")).Text = "Créé par Cédric Boboch";
                ((TextBlock)Win.FindName("intro")).Text = dossierInstalle != null
                    ? "L'Optimiseur est déjà installé sur ce PC : il va être mis à jour. Tes journaux et sauvegardes sont conservés."
                    : "Nettoyage, démarrage, pilotes, sécurité, confidentialité, surveillance en direct, boîte à outils open source… L'Optimiseur PC entretient Windows 10 et 11 de A à Z.";
                txtDossier.Text = dossierInstalle ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), Programme.Nom);
                btnAction.Content = dossierInstalle != null ? "Mettre à jour" : "Installer";
                // Installation « zéro prise de tête » : aucune option à choisir, tout est réglé automatiquement
                ((UIElement)Win.FindName("zoneInstall")).Visibility = Visibility.Collapsed;
                ((TextBlock)Win.FindName("intro")).Text += "\n\nClique sur « " + btnAction.Content + " » : tout se règle tout seul (protection antivirus, bloqueur de publicités" + (Edition == "famille" ? " et filtre familial" : "") + ", entretien automatique, sauvegarde, surveillance des clés USB). Rien d'autre à faire.";
                btnAction.Click += async (o, e) => { if (fini) { Win.Close(); return; } await Installer(); };
            }
        }

        // Édition Famille : il suffit que le nom de l'installateur contienne « Famille »
        static string Edition { get { return Path.GetFileName(Assembly.GetExecutingAssembly().Location).IndexOf("Famille", StringComparison.OrdinalIgnoreCase) >= 0 ? "famille" : "public"; } }

        static RegistryKey Hklm() { return RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64); }

        static string DossierInstalle()
        {
            try
            {
                using (RegistryKey k = Hklm().OpenSubKey(Programme.CleDesinstall))
                {
                    if (k == null) return null;
                    string d = k.GetValue("InstallLocation") as string;
                    return (d != null && Directory.Exists(d)) ? d : null;
                }
            }
            catch { return null; }
        }

        void Etat(string t, double pct) { txtEtat.Text = t; pb.Value = pct; }

        static void FermerOptimiseur()
        {
            foreach (Process p in Process.GetProcessesByName("OptimiseurPC"))
            {
                try { p.CloseMainWindow(); if (!p.WaitForExit(3000)) { p.Kill(); p.WaitForExit(5000); } } catch { }
            }
            // La surveillance garde ClamAV ouvert (clamd.exe, lancé sous le compte SYSTÈME) : on la met en pause le temps de l'installation.
            // 1) tâche désactivée puis arrêtée (sinon elle relance ClamAV) ; 2) taskkill /F, car un simple Kill() est refusé sur un processus SYSTÈME.
            Cacher("schtasks.exe", "/Change /TN \"Optimiseur PC - Surveillance\" /DISABLE");
            Cacher("schtasks.exe", "/End /TN \"Optimiseur PC - Surveillance\"");
            string[] clam = { "clamd", "clamdscan", "clamscan", "freshclam" };
            for (int essai = 0; essai < 15; essai++)
            {
                bool reste = false;
                foreach (string n in clam)
                    foreach (Process p in Process.GetProcessesByName(n)) { reste = true; Cacher("taskkill.exe", "/F /T /PID " + p.Id); }
                if (!reste) break;
                System.Threading.Thread.Sleep(1000);
            }
            System.Threading.Thread.Sleep(1000);
        }

        static void RelancerSurveillance()
        {
            Cacher("schtasks.exe", "/Change /TN \"Optimiseur PC - Surveillance\" /ENABLE");
            Cacher("schtasks.exe", "/Run /TN \"Optimiseur PC - Surveillance\"");
        }

        // Écrit un fichier ; s'il est encore verrouillé (programme en cours d'exécution), l'ancien est renommé
        // (Windows l'autorise même pour un .exe qui tourne) puis supprimé au prochain redémarrage.
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool MoveFileEx(string existant, string nouveau, int options);

        static void EcrireFichier(string chemin, Stream src)
        {
            for (int essai = 0; ; essai++)
            {
                try
                {
                    using (FileStream f = new FileStream(chemin, FileMode.Create, FileAccess.Write)) { src.CopyTo(f); }
                    return;
                }
                catch (IOException)
                {
                    if (essai == 0) { System.Threading.Thread.Sleep(1500); continue; }
                    if (essai > 1) throw;
                    string vieux = chemin + "." + DateTime.Now.Ticks + ".ancien";
                    File.Move(chemin, vieux);
                    MoveFileEx(vieux, null, 4);   // MOVEFILE_DELAY_UNTIL_REBOOT : supprimé au redémarrage
                }
                catch (UnauthorizedAccessException)
                {
                    if (essai > 0) throw;
                    try { File.SetAttributes(chemin, FileAttributes.Normal); } catch { }
                }
            }
        }

        static void Cacher(string exe, string args)
        {
            try { using (Process p = Process.Start(new ProcessStartInfo(exe, args) { CreateNoWindow = true, UseShellExecute = false })) { p.WaitForExit(15000); } } catch { }
        }

        static void Raccourci(string lnk, string cible, string dossierTravail, string description)
        {
            Raccourci(lnk, cible, dossierTravail, description, cible + ",0");
        }

        static void Raccourci(string lnk, string cible, string dossierTravail, string description, string icone)
        {
            Type t = Type.GetTypeFromProgID("WScript.Shell");
            object shell = Activator.CreateInstance(t);
            try
            {
                object s = t.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { lnk });
                Type ts = s.GetType();
                ts.InvokeMember("TargetPath", BindingFlags.SetProperty, null, s, new object[] { cible });
                ts.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, s, new object[] { dossierTravail });
                ts.InvokeMember("Description", BindingFlags.SetProperty, null, s, new object[] { description });
                ts.InvokeMember("IconLocation", BindingFlags.SetProperty, null, s, new object[] { icone });
                ts.InvokeMember("Save", BindingFlags.InvokeMethod, null, s, null);
                Marshal.ReleaseComObject(s);
            }
            finally { Marshal.ReleaseComObject(shell); }
        }

        const string CleSac = @"SYSTEM\CurrentControlSet\Control\CI\Policy";

        // -1 = n'existe pas (Windows 10), 0 = désactivé, 1 = activé, 2 = évaluation
        static int EtatSac()
        {
            try
            {
                using (RegistryKey k = Hklm().OpenSubKey(CleSac))
                {
                    object v = k == null ? null : k.GetValue("VerifiedAndReputablePolicyState");
                    return v == null ? -1 : Convert.ToInt32(v);
                }
            }
            catch { return -1; }
        }

        static void DesactiverSac(string dossierSauvegarde)
        {
            try
            {
                Process.Start(new ProcessStartInfo("reg.exe", "export \"HKLM\\" + CleSac + "\" \"" + Path.Combine(dossierSauvegarde, "Sauvegarde_ControleIntelligent_" + Environment.MachineName + ".reg") + "\" /y")
                    { CreateNoWindow = true, UseShellExecute = false }).WaitForExit(10000);
            }
            catch { }
            using (RegistryKey k = Hklm().CreateSubKey(CleSac)) { k.SetValue("VerifiedAndReputablePolicyState", 0, RegistryValueKind.DWord); }
            try
            {
                string citool = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "CiTool.exe");
                if (File.Exists(citool)) Process.Start(new ProcessStartInfo(citool, "--refresh") { CreateNoWindow = true, UseShellExecute = false }).WaitForExit(20000);
            }
            catch { }
        }

        // Écrit une ressource sur le disque. Si le fichier est encore verrouillé (programme en cours de fermeture,
        // antivirus qui l'analyse), on réessaie pendant 10 secondes, puis on renomme l'ancien fichier :
        // Windows autorise à renommer un programme même s'il tourne encore.
        static void Extraire(string ressource, string cible)
        {
            for (int essai = 0; ; essai++)
            {
                try
                {
                    using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream(ressource))
                    using (FileStream f = new FileStream(cible, FileMode.Create, FileAccess.Write, FileShare.None)) { s.CopyTo(f); }
                    return;
                }
                catch (IOException)
                {
                    if (essai < 20) { System.Threading.Thread.Sleep(500); continue; }
                    if (essai == 20 && File.Exists(cible))
                    {
                        File.Move(cible, cible + "." + DateTime.Now.Ticks + ".ancien");
                        continue;
                    }
                    throw;
                }
                catch (UnauthorizedAccessException)
                {
                    if (essai < 20) { System.Threading.Thread.Sleep(500); continue; }
                    throw;
                }
            }
        }

        static void ViderSaufSignatures(string dossier)
        {
            foreach (string f in Directory.GetFiles(dossier)) { try { File.SetAttributes(f, FileAttributes.Normal); File.Delete(f); } catch { } }
            foreach (string d in Directory.GetDirectories(dossier))
            {
                if (string.Equals(Path.GetFileName(d), "database", StringComparison.OrdinalIgnoreCase)) continue;
                ViderSaufSignatures(d);
                try { Directory.Delete(d, false); } catch { }
            }
        }

        // Outils open source embarqués (Outils.zip, préparé par Construire.bat depuis GitHub)
        static void ExtraireOutils(string cible)
        {
            using (Stream z = Assembly.GetExecutingAssembly().GetManifestResourceStream("Outils.zip"))
            {
                if (z == null) return;
                // On vide l'ancien dossier SAUF les signatures de ClamAV (« database », environ 300 Mo à retélécharger sinon)
                if (Directory.Exists(cible)) ViderSaufSignatures(cible);
                Directory.CreateDirectory(cible);
                using (ZipArchive arc = new ZipArchive(z, ZipArchiveMode.Read))
                {
                    string racine = Path.GetFullPath(cible + Path.DirectorySeparatorChar);
                    foreach (ZipArchiveEntry e in arc.Entries)
                    {
                        string chemin = Path.GetFullPath(Path.Combine(cible, e.FullName.Replace('/', Path.DirectorySeparatorChar)));
                        if (!chemin.StartsWith(racine, StringComparison.OrdinalIgnoreCase)) continue;   // sécurité : rien en dehors du dossier
                        if (e.FullName.EndsWith("/") || e.FullName.EndsWith("\\")) { Directory.CreateDirectory(chemin); continue; }
                        Directory.CreateDirectory(Path.GetDirectoryName(chemin));
                        using (Stream src = e.Open()) EcrireFichier(chemin, src);
                    }
                }
            }
        }


        // ------------------------------------------------ choix des outils à installer
        Dictionary<string, CheckBox> chkOutils = new Dictionary<string, CheckBox>();
        Dictionary<string, long> taillesOutils = new Dictionary<string, long>();
        const string UrlMesDrivers = "https://fichiers2.touslesdrivers.com/Mes_Drivers_3.0.4.exe";
        const string Sha256MesDrivers = "0788aaea249d92a84f70047efcacaa54c26320b439c490ba3ce00457955031d6";

        static string SourceOutils() { return Path.Combine(Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location), "Outils"); }

        static long TailleDossier(string d)
        {
            long t = 0;
            try { foreach (string f in Directory.GetFiles(d, "*", SearchOption.AllDirectories)) t += new FileInfo(f).Length; } catch { }
            return t;
        }

        static string Taille(long o)
        {
            if (o >= 1073741824) return (o / 1073741824.0).ToString("0.0") + " Go";
            return Math.Max(1, o / 1048576) + " Mo";
        }

        // Adresse du serveur de mises à jour (tout serveur web). Peut être remplacée par un fichier « serveur.txt » posé à côté de l'installateur.
        const string UrlServeurParDefaut = "https://exemple.invalid/optimiseur/";
        string urlServeur = "";
        bool modeServeur;
        Dictionary<string, string[]> depot = new Dictionary<string, string[]>(); // id -> fichier, sha256, url

        static string UrlServeur()
        {
            try
            {
                string f = Path.Combine(Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location), "serveur.txt");
                if (File.Exists(f)) { string u = File.ReadAllText(f).Trim(); if (u.StartsWith("http")) return u; }
            }
            catch { }
            return UrlServeurParDefaut;
        }

        static string UrlFichier(string baseUrl, string fichier)
        {
            int q = baseUrl.IndexOf('?');
            if (q >= 0) return baseUrl.Substring(0, q).TrimEnd('/') + "/" + Uri.EscapeDataString(fichier) + baseUrl.Substring(q);
            return baseUrl.TrimEnd('/') + "/" + Uri.EscapeDataString(fichier);
        }

        // Clé publique du serveur de mises à jour : depot.json et outils.json doivent porter sa signature (fichier .sig)
        const string ClePublique = "tk+oRWADnQGoXr4sLYMmar9tnh1kpY5dPyiJ4qqeMuflDanzYlzJBtpGjXMyK+9tWhyXPxtVIOduF7Y/r953I4HCSQRd0vccZ0C1AOdoZO+vkNBpJYaaLl1bMejOexZ3NZXStYzTsdDwxwO9lrADMNlhkLHn3BZe9NXMcf6zX0T1MWFUupDnK/z69vN+izH9qLJgbLqgI4QGXe8X7BAld+0qZRFoI+q1adSh5r4O4JHmkPJ/kqFOdFodnczO4AYCJ+Vh0XJakKBkReeRmLGL1C2PqehjVfjGDehX6vLITjuQZsa8imoMYH/Fsi3J2sWTH7fJavzIFY0XD73I6uOJj09y0dCDjYCmFkFc8AYvVXDyJByXeaabuCmtKbZjL0+9J1llMcZoVQ8oW8l/f45DFxUNMTtNvY4M6inEYP1lu00TeEXVi2SbO9aTO81D/XoOgcRe3Q5M/DZnD8BpmAqyrUb6w52SbYPurYO3DW19WZQ5wrS/Jo1DFnWhOmcHz4Dj";
        static byte[] TelechargerSigne(string baseUrl, string fichier)
        {
            using (WebClient wc = Client())
            {
                byte[] d = wc.DownloadData(UrlFichier(baseUrl, fichier));
                byte[] s = wc.DownloadData(UrlFichier(baseUrl, fichier + ".sig"));
                using (RSACryptoServiceProvider rsa = new RSACryptoServiceProvider())
                {
                    RSAParameters p = new RSAParameters();
                    p.Modulus = Convert.FromBase64String(ClePublique);
                    p.Exponent = new byte[] { 1, 0, 1 };
                    rsa.ImportParameters(p);
                    if (!rsa.VerifyData(d, "SHA256", s)) throw new Exception("signature invalide : " + fichier);
                }
                return d;
            }
        }

        static WebClient Client()
        {
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
            WebClient wc = new WebClient(); wc.Encoding = Encoding.UTF8;
            wc.Headers.Add("User-Agent", "OptimiseurPC-CedricBoboch");
            return wc;
        }

        void AjouterCaseOutil(StackPanel liste, string id, string nom, string desc, long t)
        {
            taillesOutils[id] = t;
            CheckBox c = new CheckBox { IsChecked = true, Content = nom + "   (" + Taille(t) + ")", ToolTip = desc == "" ? null : desc, Margin = new Thickness(0, 4, 0, 0) };
            c.Checked += (o, e) => MajTotal(); c.Unchecked += (o, e) => MajTotal();
            chkOutils[id] = c; liste.Children.Add(c);
        }

        static IEnumerable<string[]> LireObjets(string json)
        {
            foreach (Match m in Regex.Matches(json, "\\{[^{}]*\\}"))
            {
                string o = m.Value;
                Func<string, string> champ = k => { Match x = Regex.Match(o, "\"" + k + "\"\\s*:\\s*(\"((?:[^\"\\\\]|\\\\.)*)\"|(\\d+))"); return !x.Success ? "" : x.Groups[2].Success && x.Groups[2].Value != "" ? Regex.Unescape(x.Groups[2].Value) : x.Groups[3].Value; };
                yield return new string[] { champ("id"), champ("nom"), champ("desc"), champ("taille"), champ("fichier"), champ("sha256"), champ("url"), Regex.IsMatch(o, "\"app\"\\s*:\\s*true") ? "1" : "" };
            }
        }

        void ChargerListeOutils()
        {
            StackPanel liste = (StackPanel)Win.FindName("listeOutils");
            string src = SourceOutils(), man = Path.Combine(src, "outils.json");
            ((Button)Win.FindName("toutCocher")).Click += (o, e) => { foreach (CheckBox c in chkOutils.Values) c.IsChecked = true; ((CheckBox)Win.FindName("mesDrivers")).IsChecked = true; };
            ((Button)Win.FindName("toutDecocher")).Click += (o, e) => { foreach (CheckBox c in chkOutils.Values) c.IsChecked = false; ((CheckBox)Win.FindName("mesDrivers")).IsChecked = false; };
            if (File.Exists(man))
            {
                foreach (string[] o in LireObjets(File.ReadAllText(man, Encoding.UTF8)))
                {
                    long t = TailleDossier(Path.Combine(src, o[0]));
                    if (t > 0) AjouterCaseOutil(liste, o[0], o[1], o[2], t);
                }
                MajTotal();
                return;
            }
            urlServeur = UrlServeur();
            if (urlServeur == "")
            {
                liste.Children.Add(new TextBlock { Text = "Aucun dossier « Outils » à côté de l'installateur : seul l'Optimiseur sera installé.", Foreground = Brushes.Orange, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 0) });
                MajTotal();
                return;
            }
            // Mode serveur : liste téléchargée depuis le serveur de mises à jour
            TextBlock attente = new TextBlock { Text = "Recherche des outils sur le serveur…", Foreground = Brushes.Gray, Margin = new Thickness(0, 4, 0, 0) };
            liste.Children.Add(attente);
            btnAction.IsEnabled = false;   // pas d'installation tant que la liste du serveur n'est pas arrivée
            string u = urlServeur;
            Task.Run(() => Encoding.UTF8.GetString(TelechargerSigne(u, "depot.json")).TrimStart((char)0xFEFF)).ContinueWith(t => Win.Dispatcher.BeginInvoke(new Action(() =>
            {
                liste.Children.Remove(attente);
                btnAction.IsEnabled = true;
                if (t.IsFaulted || t.Result == null)
                {
                    liste.Children.Add(new TextBlock { Text = "Serveur injoignable : vérifie la connexion Internet. Seul l'Optimiseur sera installé (ses outils pourront être ajoutés plus tard).", Foreground = Brushes.Orange, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 0) });
                    MajTotal(); return;
                }
                modeServeur = true;
                foreach (string[] o in LireObjets(t.Result))
                {
                    long taille; long.TryParse(o[3], out taille);
                    if (o[0] == "" || o[4] == "" || o[5] == "" || o[7] == "1" || o[0] == "optimiseur") continue;   // l'entrée app:true est le logiciel lui-même, pas un outil .zip
                    depot[o[0]] = new string[] { o[4], o[5], o[6] };
                    AjouterCaseOutil(liste, o[0], o[1], o[2], taille);
                }
                MajTotal();
            })));
            MajTotal();
        }

        // Télécharge chaque outil coché depuis le serveur, vérifie l'empreinte SHA-256, puis l'extrait dans Outils\<id>
        List<string> InstallerDepuisServeur(string dossierOutils, HashSet<string> choix, Action<double, string> progression)
        {
            List<string> echecs = new List<string>();
            Directory.CreateDirectory(dossierOutils);
            long total = 0, fait = 0;
            foreach (string id in choix) total += taillesOutils.ContainsKey(id) ? taillesOutils[id] : 0;
            byte[] tampon = new byte[1024 * 1024];
            foreach (string id in choix)
            {
                if (!depot.ContainsKey(id)) continue;
                string[] d = depot[id];
                string url = d[2] != "" ? d[2] : UrlFichier(urlServeur, d[0]);
                string tmp = Path.Combine(Path.GetTempPath(), "opc_" + d[0]);
                bool ok = false;
                for (int essai = 0; essai < 3 && !ok; essai++)
                {
                    long debut = fait;
                    try
                    {
                        HttpWebRequest rq = (HttpWebRequest)WebRequest.Create(url);
                        rq.UserAgent = "OptimiseurPC-CedricBoboch"; rq.Timeout = 60000; rq.ReadWriteTimeout = 120000;
                        using (WebResponse rp = rq.GetResponse())
                        using (Stream e = rp.GetResponseStream())
                        using (FileStream f = File.Create(tmp))
                        using (SHA256 sha = SHA256.Create())
                        {
                            int n; DateTime dernier = DateTime.MinValue;
                            while ((n = e.Read(tampon, 0, tampon.Length)) > 0)
                            {
                                f.Write(tampon, 0, n); sha.TransformBlock(tampon, 0, n, null, 0); fait += n;
                                if ((DateTime.Now - dernier).TotalMilliseconds > 300) { dernier = DateTime.Now; progression(total > 0 ? fait * 100.0 / total : 0, id + " (" + (fait / 1048576) + " / " + (total / 1048576) + " Mo)"); }
                            }
                            sha.TransformFinalBlock(tampon, 0, 0);
                            ok = BitConverter.ToString(sha.Hash).Replace("-", "").ToLowerInvariant() == d[1].ToLowerInvariant();
                        }
                    }
                    catch { ok = false; }
                    if (!ok) { fait = debut; try { File.Delete(tmp); } catch { } }
                }
                if (!ok) { echecs.Add(id); continue; }
                string cible = Path.Combine(dossierOutils, id);
                try
                {
                    progression(total > 0 ? fait * 100.0 / total : 0, id + " : installation…");
                    // Extraction à côté puis échange : si un fichier de l'ancienne version est verrouillé,
                    // l'ancienne version reste intacte au lieu d'être à moitié effacée.
                    string neuf = cible + ".nouveau", ancien = cible + ".ancien";
                    if (Directory.Exists(neuf)) Directory.Delete(neuf, true);
                    ZipFile.ExtractToDirectory(tmp, neuf);
                    if (Directory.Exists(ancien)) Directory.Delete(ancien, true);
                    if (Directory.Exists(cible)) Directory.Move(cible, ancien);
                    Directory.Move(neuf, cible);
                    try { if (Directory.Exists(ancien)) Directory.Delete(ancien, true); } catch { }
                }
                catch { echecs.Add(id); try { if (Directory.Exists(cible + ".nouveau")) Directory.Delete(cible + ".nouveau", true); } catch { } }
                try { File.Delete(tmp); } catch { }
            }
            try { File.WriteAllBytes(Path.Combine(dossierOutils, "outils.json"), TelechargerSigne(urlServeur, "outils.json")); } catch { }
            try { using (WebClient wc = Client()) wc.DownloadFile(UrlFichier(urlServeur, "LICENCES.txt"), Path.Combine(dossierOutils, "LICENCES.txt")); } catch { }
            return echecs;
        }

        void MajTotal()
        {
            long t = 0; int n = 0;
            foreach (KeyValuePair<string, CheckBox> kv in chkOutils) if (kv.Value.IsChecked == true) { t += taillesOutils[kv.Key]; n++; }
            ((TextBlock)Win.FindName("totalOutils")).Text = n + " outil(s) — " + Taille(t);
        }

        // Ne garde dans outils.json que les outils installés (+ Mes Drivers s'il a été téléchargé)
        static void FiltrerManifeste(string dossierOutils, HashSet<string> garder, bool mesDrivers)
        {
            string man = Path.Combine(dossierOutils, "outils.json");
            List<string> objets = new List<string>();
            if (File.Exists(man))
                foreach (Match m in Regex.Matches(File.ReadAllText(man, Encoding.UTF8), "\\{[^{}]*\\}"))
                {
                    Match id = Regex.Match(m.Value, "\"id\"\\s*:\\s*\"([^\"]+)\"");
                    if (id.Success && garder.Contains(id.Groups[1].Value)) objets.Add(m.Value);
                }
            if (mesDrivers)
                objets.Add("{ \"id\": \"mesdrivers\", \"nom\": \"Mes Drivers (TousLesDrivers.com)\", \"version\": \"3.0.4\", \"chemin\": \"mesdrivers\\\\Mes_Drivers_3.0.4.exe\", \"type\": \"exe\", " +
                           "\"desc\": \"Outil français de détection des pilotes : il analyse le PC et ouvre la liste des pilotes à jour sur TousLesDrivers.com.\", \"licence\": \"Gratuit (propriétaire, TousLesDrivers.com)\", " +
                           "\"repo\": \"touslesdrivers.com\", \"source\": \"https://www.touslesdrivers.com/index.php?v_page=29\", \"date\": \"" + DateTime.Now.ToString("yyyy-MM-dd") + "\" }");
            Directory.CreateDirectory(dossierOutils);
            File.WriteAllText(man, "[\r\n" + string.Join(",\r\n", objets) + "\r\n]", new UTF8Encoding(false));
        }

        // Téléchargement officiel de Mes Drivers + vérification de l'empreinte ou de la signature « Tous Les Drivers »
        static string TelechargerMesDrivers(string dossierOutils)
        {
            try
            {
                ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
                string d = Path.Combine(dossierOutils, "mesdrivers"); Directory.CreateDirectory(d);
                string f = Path.Combine(d, "Mes_Drivers_3.0.4.exe"), tmp = f + ".tmp";
                using (WebClient wc = new WebClient()) { wc.Headers.Add("User-Agent", "OptimiseurPC-CedricBoboch"); wc.DownloadFile(UrlMesDrivers, tmp); }
                string h;
                using (SHA256 sha = SHA256.Create()) using (FileStream fs = File.OpenRead(tmp)) h = BitConverter.ToString(sha.ComputeHash(fs)).Replace("-", "").ToLowerInvariant();
                bool ok = h == Sha256MesDrivers;
                if (!ok)
                {
                    ProcessStartInfo psi = new ProcessStartInfo("powershell.exe", "-NoProfile -Command \"$s=Get-AuthenticodeSignature -LiteralPath '" + tmp.Replace("'", "''") + "'; if ($s.Status -eq 'Valid' -and $s.SignerCertificate.Subject -match 'Tous Les Drivers') { 'OK' }\"");
                    psi.UseShellExecute = false; psi.CreateNoWindow = true; psi.RedirectStandardOutput = true;
                    using (Process p = Process.Start(psi)) { ok = p.StandardOutput.ReadToEnd().Trim() == "OK"; p.WaitForExit(); }
                }
                if (!ok) { File.Delete(tmp); return "fichier refusé (signature non reconnue)"; }
                if (File.Exists(f)) File.Delete(f);
                File.Move(tmp, f);
                return null;
            }
            catch (Exception ex) { return ex.Message; }
        }

        // Copie du dossier Outils posé à côté de l'installateur (version complète, hors ligne)
        static void CopierOutils(string source, string cible, HashSet<string> garder, Action<double, string> progression)
        {
            List<string> l = new List<string>();
            foreach (string f in Directory.GetFiles(source, "*", SearchOption.AllDirectories))
            {
                string rel0 = f.Substring(source.TrimEnd('\\').Length + 1);
                if (!rel0.Contains("\\") || garder.Contains(rel0.Split('\\')[0])) l.Add(f);
            }
            string[] fichiers = l.ToArray();
            long total = 0, fait = 0;
            foreach (string f in fichiers) total += new FileInfo(f).Length;
            if (Directory.Exists(cible)) { try { Directory.Delete(cible, true); } catch { } }
            byte[] tampon = new byte[4 * 1024 * 1024];
            DateTime dernier = DateTime.MinValue;
            foreach (string f in fichiers)
            {
                string rel = f.Substring(source.TrimEnd('\\').Length + 1);
                string dst = Path.Combine(cible, rel);
                Directory.CreateDirectory(Path.GetDirectoryName(dst));
                using (FileStream i = File.OpenRead(f))
                using (FileStream o = File.Create(dst))
                {
                    int n;
                    while ((n = i.Read(tampon, 0, tampon.Length)) > 0)
                    {
                        o.Write(tampon, 0, n);
                        fait += n;
                        if ((DateTime.Now - dernier).TotalMilliseconds > 250)
                        {
                            dernier = DateTime.Now;
                            progression(total > 0 ? fait * 100.0 / total : 100, rel.Split('\\')[0] + " (" + (fait / 1048576) + " / " + (total / 1048576) + " Mo)");
                        }
                    }
                }
            }
        }

        static void NettoyerAnciens(string dossier)
        {
            try { foreach (string f in Directory.GetFiles(dossier, "*.ancien")) { try { File.Delete(f); } catch { } } } catch { }
        }

        static void TacheDemarrage(bool activer, string exe, string dossier)
        {
            string ps = activer
                ? "$a=New-ScheduledTaskAction -Execute '" + exe.Replace("'", "''") + "' -Argument '/reduit' -WorkingDirectory '" + dossier.Replace("'", "''") + "';" +
                  "$u=$env:USERDOMAIN+'\\'+$env:USERNAME;$t=New-ScheduledTaskTrigger -AtLogOn -User $u;$t.Delay='PT30S';" +
                  "$p=New-ScheduledTaskPrincipal -UserId $u -LogonType Interactive -RunLevel Highest;" +
                  "$s=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew;" +
                  "Register-ScheduledTask -TaskName 'Optimiseur PC' -Action $a -Trigger $t -Principal $p -Settings $s -Force | Out-Null"
                : "Unregister-ScheduledTask -TaskName 'Optimiseur PC' -Confirm:$false -ErrorAction SilentlyContinue";
            try
            {
                string b64 = Convert.ToBase64String(System.Text.Encoding.Unicode.GetBytes(ps));
                Process pr = Process.Start(new ProcessStartInfo("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -EncodedCommand " + b64) { CreateNoWindow = true, UseShellExecute = false });
                pr.WaitForExit(30000);
            }
            catch { }
        }

        static string LnkSac() { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory), "Contrôle intelligent des applications.lnk"); }

        static string LnkBureau() { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory), Programme.Nom + ".lnk"); }
        static string LnkMenu() { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms), Programme.Nom + ".lnk"); }

        async Task Installer()
        {
            string dest = txtDossier.Text.Trim();
            if (dest == "") return;
            bool bureau = chkBureau.IsChecked == true, menu = chkMenu.IsChecked == true, lancer = chkLancer.IsChecked == true;
            bool auto = chkAuto.IsChecked == true;
            HashSet<string> choix = new HashSet<string>();
            foreach (KeyValuePair<string, CheckBox> kv in chkOutils) if (kv.Value.IsChecked == true) choix.Add(kv.Key);
            bool mesDr = ((CheckBox)Win.FindName("mesDrivers")).IsChecked == true;
            bool raccSac = chkRaccSac.IsChecked == true, sac = chkSac.IsChecked == true && ((UIElement)Win.FindName("zoneSac")).Visibility == Visibility.Visible;
            btnAction.IsEnabled = false;
            try
            {
                Etat("Fermeture de l'Optimiseur s'il est ouvert...", 10);
                await Task.Run(() => FermerOptimiseur());

                Etat("Copie des fichiers...", 30);
                string exe = Path.Combine(dest, "OptimiseurPC.exe");
                string desinst = Path.Combine(dest, "Desinstaller.exe");
                await Task.Run(() =>
                {
                    Directory.CreateDirectory(dest);
                    NettoyerAnciens(dest);
                    Extraire("OptimiseurPC.exe", exe);
                    Extraire("Controle_Intelligent_Applications.bat", Path.Combine(dest, "Controle_Intelligent_Applications.bat"));
                    string moi = Assembly.GetExecutingAssembly().Location;
                    if (!string.Equals(moi, desinst, StringComparison.OrdinalIgnoreCase)) File.Copy(moi, desinst, true);
                });

                string source = Path.Combine(Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location), "Outils");
                if (!modeServeur && File.Exists(Path.Combine(source, "outils.json")) && !string.Equals(Path.GetFullPath(source), Path.GetFullPath(Path.Combine(dest, "Outils")), StringComparison.OrdinalIgnoreCase))
                {
                    await Task.Run(() => CopierOutils(source, Path.Combine(dest, "Outils"), choix, (pct, nom) =>
                        Win.Dispatcher.BeginInvoke(new Action(() => Etat("Copie des outils intégrés : " + nom, 30 + pct * 0.25)))));
                }
                else if (modeServeur && choix.Count > 0)
                {
                    Etat("Téléchargement des outils...", 30);
                    List<string> echecs = await Task.Run(() => InstallerDepuisServeur(Path.Combine(dest, "Outils"), choix, (pct, nom) =>
                        Win.Dispatcher.BeginInvoke(new Action(() => Etat("Téléchargement : " + nom, 30 + pct * 0.25)))));
                    foreach (string ech in echecs) choix.Remove(ech);
                    if (echecs.Count > 0) MessageBox.Show(Win, "Ces outils n'ont pas pu être téléchargés : " + string.Join(", ", echecs) + ".\nLe reste est installé. Tu pourras relancer l'installateur plus tard pour les ajouter.", "Optimiseur PC", MessageBoxButton.OK, MessageBoxImage.Information);
                }
                else
                {
                    await Task.Run(() => ExtraireOutils(Path.Combine(dest, "Outils")));
                    // Aucune source d'outils utilisée (serveur injoignable, rien coché) : on garde dans le manifeste
                    // les outils déjà installés, sinon ils disparaissent de l'Optimiseur alors que leurs fichiers restent.
                    string dejaOutils = Path.Combine(dest, "Outils");
                    if (Directory.Exists(dejaOutils))
                        foreach (string sd in Directory.GetDirectories(dejaOutils))
                            if (!Path.GetFileName(sd).Equals("mesdrivers", StringComparison.OrdinalIgnoreCase)) choix.Add(Path.GetFileName(sd));
                }
                if (mesDr)
                {
                    Etat("Téléchargement de Mes Drivers sur TousLesDrivers.com...", 56);
                    string err = await Task.Run(() => TelechargerMesDrivers(Path.Combine(dest, "Outils")));
                    if (err != null) { mesDr = false; MessageBox.Show(Win, "Mes Drivers n'a pas pu être téléchargé (" + err + ").\nLe reste de l'installation continue ; le bouton TousLesDrivers ouvrira le site à la place.", "Optimiseur PC", MessageBoxButton.OK, MessageBoxImage.Information); }
                }
                await Task.Run(() => FiltrerManifeste(Path.Combine(dest, "Outils"), choix, mesDr));

                Etat("Création des raccourcis...", 60);
                if (bureau) Raccourci(LnkBureau(), exe, dest, "Optimiseur PC - créé par Cédric Boboch");
                else if (File.Exists(LnkBureau())) File.Delete(LnkBureau());
                if (menu) Raccourci(LnkMenu(), exe, dest, "Optimiseur PC - créé par Cédric Boboch");
                else if (File.Exists(LnkMenu())) File.Delete(LnkMenu());
                string bat = Path.Combine(dest, "Controle_Intelligent_Applications.bat");
                string icoSecu = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "SecurityHealthSystray.exe");
                if (raccSac) Raccourci(LnkSac(), bat, dest, "Désactiver ou réactiver le Contrôle intelligent des applications (Optimiseur PC)", File.Exists(icoSecu) ? icoSecu + ",0" : bat + ",0");
                else if (File.Exists(LnkSac())) File.Delete(LnkSac());

                Etat("Démarrage avec Windows...", 65);
                await Task.Run(() => TacheDemarrage(auto, exe, dest));

                if (sac)
                {
                    Etat("Désactivation du Contrôle intelligent des applications...", 70);
                    await Task.Run(() => DesactiverSac(dest));
                }

                Etat("Inscription dans « Applications installées »...", 80);
                using (RegistryKey k = Hklm().CreateSubKey(Programme.CleDesinstall))
                {
                    k.SetValue("DisplayName", Programme.Nom);
                    k.SetValue("DisplayVersion", Programme.Version);
                    k.SetValue("Publisher", "Cédric Boboch");
                    k.SetValue("DisplayIcon", exe + ",0");
                    k.SetValue("InstallLocation", dest);
                    k.SetValue("UninstallString", "\"" + desinst + "\" /desinstaller");
                    k.SetValue("InstallDate", DateTime.Now.ToString("yyyyMMdd"));
                    k.SetValue("EstimatedSize", (int)((new FileInfo(exe).Length + new FileInfo(desinst).Length) / 1024), RegistryValueKind.DWord);
                    k.SetValue("NoModify", 1, RegistryValueKind.DWord);
                    k.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                }

                await Task.Run(() => RelancerSurveillance());
                Etat("Installation terminée.", 100);
                int etatFinal = EtatSac();
                if (etatFinal == 1 || etatFinal == 2)
                    MessageBox.Show(Win, "Installation terminée.\n\nLe Contrôle intelligent des applications est toujours actif sur ce PC.\n\nSi l'Optimiseur ne se lance pas, ouvre d'abord le raccourci « Contrôle intelligent des applications » sur le Bureau, choisis 1 pour le désactiver, puis relance l'Optimiseur.",
                        "Optimiseur PC — important", MessageBoxButton.OK, MessageBoxImage.Warning);
                btnAction.Content = "Fermer";
                btnAction.IsEnabled = true;
                fini = true;
                if (true)
                {
                    try { Process.Start(new ProcessStartInfo(exe, Edition) { WorkingDirectory = dest, UseShellExecute = true }); } catch { }
                    Win.Close();
                }
            }
            catch (Exception ex)
            {
                // la surveillance a été mise en pause au début : on la remet en route même si l'installation a échoué
                Task.Run(() => RelancerSurveillance());   // (pas d'await possible dans un catch en C# 5)
                Etat("Erreur : " + ex.Message, 0);
                btnAction.IsEnabled = true;
            }
        }

        async Task Desinstaller(string dossier)
        {
            if (MessageBox.Show(Win, "Supprimer l'Optimiseur PC de ce PC ?", "Désinstallation", MessageBoxButton.YesNo, MessageBoxImage.Question) != MessageBoxResult.Yes) return;
            bool garder = chkGarder.IsChecked == true;
            btnAction.IsEnabled = false;
            try
            {
                Etat("Fermeture de l'Optimiseur...", 15);
                await Task.Run(() => FermerOptimiseur());
                Etat("Suppression des raccourcis...", 40);
                foreach (string l in new string[] { LnkBureau(), LnkMenu(), LnkSac() }) if (File.Exists(l)) File.Delete(l);
                Etat("Suppression du démarrage automatique...", 50);
                await Task.Run(() => TacheDemarrage(false, null, null));
                Etat("Suppression des fichiers...", 60);
                string exe = Path.Combine(dossier, "OptimiseurPC.exe");
                if (File.Exists(exe)) File.Delete(exe);   // verrouillé : l'erreur arrive AVANT d'effacer l'inscription, on peut réessayer
                Etat("Suppression de l'inscription...", 80);
                try { Hklm().DeleteSubKeyTree(Programme.CleDesinstall, false); } catch { }
                string batSac = Path.Combine(dossier, "Controle_Intelligent_Applications.bat");
                if (!garder && File.Exists(batSac)) File.Delete(batSac);
                try { if (Directory.Exists(Path.Combine(dossier, "Outils"))) Directory.Delete(Path.Combine(dossier, "Outils"), true); } catch { }
                // Le désinstalleur ne peut pas s'effacer lui-même pendant qu'il tourne : Windows le fera 3 secondes après sa fermeture.
                // Suppression récursive uniquement si le dossier est bien « ...\Optimiseur PC » (jamais un lecteur, Program Files, Téléchargements...)
                string dossierNet = dossier.TrimEnd('\\', '/');
                bool dossierAMoi = string.Equals(Path.GetFileName(dossierNet), Programme.Nom, StringComparison.OrdinalIgnoreCase)
                                   && !string.Equals(dossierNet, (Path.GetPathRoot(dossier) ?? "").TrimEnd('\\'), StringComparison.OrdinalIgnoreCase);
                string cmd = (garder || !dossierAMoi)
                    ? "/c timeout /t 3 /nobreak >nul & del /f /q \"" + Path.Combine(dossier, "Desinstaller.exe") + "\""
                    : "/c timeout /t 3 /nobreak >nul & rmdir /s /q \"" + dossier + "\"";
                Process.Start(new ProcessStartInfo("cmd.exe", cmd) { CreateNoWindow = true, UseShellExecute = false, WorkingDirectory = Path.GetTempPath() });
                Etat("L'Optimiseur PC a été désinstallé." + (garder ? " Journaux et sauvegardes conservés dans " + dossier : ""), 100);
                btnAction.Content = "Fermer";
                btnAction.Background = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(0x33, 0x33, 0x4A));
                btnAction.IsEnabled = true;
                fini = true;
            }
            catch (Exception ex)
            {
                Etat("Erreur : " + ex.Message, 0);
                btnAction.IsEnabled = true;
            }
        }
    }
}
