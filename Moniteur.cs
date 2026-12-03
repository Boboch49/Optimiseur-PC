// Optimiseur PC - surveillance en direct (processeur, RAM, carte graphique, températures)
// Créé par Cédric Boboch
// Utilise uniquement des API intégrées à Windows : compteurs PDH (noms anglais, indépendants de la langue),
// GlobalMemoryStatusEx et D3DKMT (la même source que le Gestionnaire des tâches pour la température GPU).
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Management;

namespace OptimiseurPC
{
    public class Mesures
    {
        public double Cpu = -1, Ram = -1, RamUtilisee, RamTotale, Gpu = -1, Vram = -1;
        public double TempGpu = -1, TempZone = -1, VentiloGpu = -1, TempCpu = -1;
        public string SourceCpu = "";
    }

    public class Moniteur : IDisposable
    {
        // ---------------------------------------------------------------- PDH
        [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhOpenQuery(string src, IntPtr user, out IntPtr query);
        [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhAddEnglishCounter(IntPtr query, string path, IntPtr user, out IntPtr counter);
        [DllImport("pdh.dll")] static extern uint PdhCollectQueryData(IntPtr query);
        [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhGetFormattedCounterArray(IntPtr counter, uint format, ref uint bufSize, out uint count, IntPtr buffer);
        [DllImport("pdh.dll")] static extern uint PdhCloseQuery(IntPtr query);
        const uint PDH_FMT_DOUBLE = 0x00000200, PDH_FMT_NOCAP100 = 0x00008000, PDH_MORE_DATA = 0x800007D2;

        // ---------------------------------------------------------------- RAM
        [StructLayout(LayoutKind.Sequential)]
        class MEMORYSTATUSEX
        {
            public uint dwLength = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX));
            public uint dwMemoryLoad; public ulong ullTotalPhys, ullAvailPhys, ullTotalPageFile, ullAvailPageFile, ullTotalVirtual, ullAvailVirtual, ullAvailExtendedVirtual;
        }
        [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx([In, Out] MEMORYSTATUSEX m);

        // ---------------------------------------------------------- D3DKMT (GPU)
        [StructLayout(LayoutKind.Sequential)] struct D3DKMT_ENUMADAPTERS2 { public uint NumAdapters; public IntPtr pAdapters; }
        [StructLayout(LayoutKind.Sequential)] struct D3DKMT_ADAPTERINFO { public uint hAdapter; public uint LuidLow; public int LuidHigh; public uint NumOfSources; public int bPrecise; }
        [StructLayout(LayoutKind.Sequential)] struct D3DKMT_QUERYADAPTERINFO { public uint hAdapter; public int Type; public IntPtr pData; public uint DataSize; }
        [DllImport("gdi32.dll")] static extern int D3DKMTEnumAdapters2(ref D3DKMT_ENUMADAPTERS2 e);
        [DllImport("gdi32.dll")] static extern int D3DKMTQueryAdapterInfo(ref D3DKMT_QUERYADAPTERINFO q);
        const int KMTQAITYPE_ADAPTERPERFDATA = 62;
        const int PERFDATA_TAILLE = 64, OFFSET_VENTILO = 48, OFFSET_TEMP = 56;

        IntPtr requete;
        IntPtr cCpu, cGpu, cVram, cZoneHP, cZone;
        List<uint> adaptateurs = new List<uint>();
        uint adaptateurTemp = 0;
        bool premier = true;

        public Moniteur()
        {
            if (PdhOpenQuery(null, IntPtr.Zero, out requete) != 0) { requete = IntPtr.Zero; return; }
            if (PdhAddEnglishCounter(requete, @"\Processor Information(_Total)\% Processor Utility", IntPtr.Zero, out cCpu) != 0)
                PdhAddEnglishCounter(requete, @"\Processor(_Total)\% Processor Time", IntPtr.Zero, out cCpu);
            PdhAddEnglishCounter(requete, @"\GPU Engine(*)\Utilization Percentage", IntPtr.Zero, out cGpu);
            PdhAddEnglishCounter(requete, @"\GPU Adapter Memory(*)\Dedicated Usage", IntPtr.Zero, out cVram);
            PdhAddEnglishCounter(requete, @"\Thermal Zone Information(*)\High Precision Temperature", IntPtr.Zero, out cZoneHP);
            PdhAddEnglishCounter(requete, @"\Thermal Zone Information(*)\Temperature", IntPtr.Zero, out cZone);
            PdhCollectQueryData(requete);
            ListerAdaptateurs();
        }

        void ListerAdaptateurs()
        {
            try
            {
                D3DKMT_ENUMADAPTERS2 e = new D3DKMT_ENUMADAPTERS2();
                if (D3DKMTEnumAdapters2(ref e) != 0 || e.NumAdapters == 0) return;
                int taille = Marshal.SizeOf(typeof(D3DKMT_ADAPTERINFO));
                e.pAdapters = Marshal.AllocHGlobal(taille * (int)e.NumAdapters);
                try
                {
                    if (D3DKMTEnumAdapters2(ref e) != 0) return;
                    for (int i = 0; i < e.NumAdapters; i++)
                    {
                        D3DKMT_ADAPTERINFO a = (D3DKMT_ADAPTERINFO)Marshal.PtrToStructure(new IntPtr(e.pAdapters.ToInt64() + i * taille), typeof(D3DKMT_ADAPTERINFO));
                        adaptateurs.Add(a.hAdapter);
                    }
                }
                finally { Marshal.FreeHGlobal(e.pAdapters); }
            }
            catch { }
        }

        // Renvoie (nom d'instance, valeur) pour un compteur à instances multiples
        List<KeyValuePair<string, double>> Valeurs(IntPtr compteur, bool sansPlafond)
        {
            List<KeyValuePair<string, double>> r = new List<KeyValuePair<string, double>>();
            if (compteur == IntPtr.Zero) return r;
            uint fmt = PDH_FMT_DOUBLE | (sansPlafond ? PDH_FMT_NOCAP100 : 0);
            uint taille = 0, n;
            uint s = PdhGetFormattedCounterArray(compteur, fmt, ref taille, out n, IntPtr.Zero);
            if (s != PDH_MORE_DATA || taille == 0) return r;
            IntPtr buf = Marshal.AllocHGlobal((int)taille);
            try
            {
                if (PdhGetFormattedCounterArray(compteur, fmt, ref taille, out n, buf) != 0) return r;
                int pas = IntPtr.Size == 8 ? 24 : 16;
                int offVal = IntPtr.Size == 8 ? 16 : 8;
                for (int i = 0; i < n; i++)
                {
                    IntPtr item = new IntPtr(buf.ToInt64() + i * pas);
                    string nom = Marshal.PtrToStringUni(Marshal.ReadIntPtr(item));
                    int statut = Marshal.ReadInt32(new IntPtr(item.ToInt64() + IntPtr.Size));
                    if (statut != 0 && statut != 1) continue;   // PDH_CSTATUS_VALID_DATA / NEW_DATA
                    double v = BitConverter.Int64BitsToDouble(Marshal.ReadInt64(new IntPtr(item.ToInt64() + offVal)));
                    r.Add(new KeyValuePair<string, double>(nom ?? "", v));
                }
            }
            finally { Marshal.FreeHGlobal(buf); }
            return r;
        }

        double PerfGpu(uint hAdapter, int offset)
        {
            IntPtr buf = Marshal.AllocHGlobal(PERFDATA_TAILLE);
            try
            {
                for (int i = 0; i < PERFDATA_TAILLE; i++) Marshal.WriteByte(buf, i, 0);
                D3DKMT_QUERYADAPTERINFO q = new D3DKMT_QUERYADAPTERINFO { hAdapter = hAdapter, Type = KMTQAITYPE_ADAPTERPERFDATA, pData = buf, DataSize = PERFDATA_TAILLE };
                if (D3DKMTQueryAdapterInfo(ref q) != 0) return -1;
                return (uint)Marshal.ReadInt32(new IntPtr(buf.ToInt64() + offset));
            }
            catch { return -1; }
            finally { Marshal.FreeHGlobal(buf); }
        }

        // Température processeur via LibreHardwareMonitor (ou OpenHardwareMonitor) s'il tourne : il publie ses capteurs dans WMI
        DateTime prochainEssaiLhm = DateTime.MinValue;
        string espaceLhm = null;

        double TempCpuLhm(out string source)
        {
            source = "";
            if (espaceLhm == null)
            {
                if (DateTime.Now < prochainEssaiLhm) return -1;
                prochainEssaiLhm = DateTime.Now.AddSeconds(15);
                foreach (string ns in new string[] { @"root\LibreHardwareMonitor", @"root\OpenHardwareMonitor" })
                {
                    try
                    {
                        using (ManagementObjectSearcher s = new ManagementObjectSearcher(ns, "SELECT Name FROM Sensor WHERE SensorType='Temperature'"))
                        using (ManagementObjectCollection r = s.Get()) { if (r.Count > 0) { espaceLhm = ns; break; } }
                    }
                    catch { }
                }
                if (espaceLhm == null) return -1;
            }
            try
            {
                double meilleur = -1; int rang = 99;
                using (ManagementObjectSearcher s = new ManagementObjectSearcher(espaceLhm, "SELECT Name, Value, Parent FROM Sensor WHERE SensorType='Temperature'"))
                using (ManagementObjectCollection r = s.Get())
                {
                    foreach (ManagementObject o in r)
                    {
                        string parent = Convert.ToString(o["Parent"]) ?? "";
                        if (parent.IndexOf("cpu", StringComparison.OrdinalIgnoreCase) < 0) continue;
                        string nom = Convert.ToString(o["Name"]) ?? "";
                        double v = Convert.ToDouble(o["Value"]);
                        if (v <= 0 || v > 130) continue;
                        int rg = nom.StartsWith("CPU Package") ? 0 : nom.StartsWith("Core (Tctl/Tdie)") ? 1 : nom.StartsWith("Core Max") ? 2 : nom.StartsWith("Core Average") ? 3 : 4;
                        if (rg < rang || (rg == rang && v > meilleur)) { rang = rg; meilleur = v; }
                    }
                }
                if (meilleur < 0) { espaceLhm = null; return -1; }
                source = espaceLhm.EndsWith("LibreHardwareMonitor") ? "LibreHardwareMonitor" : "OpenHardwareMonitor";
                return meilleur;
            }
            catch { espaceLhm = null; return -1; }
        }

        public Mesures Lire()
        {
            Mesures m = new Mesures();
            try
            {
                MEMORYSTATUSEX mem = new MEMORYSTATUSEX();
                if (GlobalMemoryStatusEx(mem))
                {
                    m.RamTotale = mem.ullTotalPhys; m.RamUtilisee = mem.ullTotalPhys - mem.ullAvailPhys;
                    m.Ram = m.RamTotale > 0 ? m.RamUtilisee / m.RamTotale * 100 : -1;
                }
            }
            catch { }

            if (requete != IntPtr.Zero)
            {
                PdhCollectQueryData(requete);
                if (!premier)
                {
                    List<KeyValuePair<string, double>> cpu = Valeurs(cCpu, false);
                    if (cpu.Count > 0) m.Cpu = Math.Min(100, cpu[0].Value);

                    // Charge GPU : somme par type de moteur (3D, vidéo, copie...), on garde le plus élevé (méthode du Gestionnaire des tâches)
                    Dictionary<string, double> parType = new Dictionary<string, double>();
                    foreach (KeyValuePair<string, double> kv in Valeurs(cGpu, true))
                    {
                        int i = kv.Key.IndexOf("engtype_", StringComparison.OrdinalIgnoreCase);
                        string type = i >= 0 ? kv.Key.Substring(i) : "?";
                        double total; parType.TryGetValue(type, out total);
                        parType[type] = total + kv.Value;
                    }
                    if (parType.Count > 0) { double max = 0; foreach (double v in parType.Values) if (v > max) max = v; m.Gpu = Math.Min(100, max); }

                    List<KeyValuePair<string, double>> vram = Valeurs(cVram, true);
                    if (vram.Count > 0) { double tot = 0, max = 0; foreach (KeyValuePair<string, double> kv in vram) { tot += kv.Value; if (kv.Value > max) max = kv.Value; } m.Vram = max; }

                    double zone = -1;
                    foreach (KeyValuePair<string, double> kv in Valeurs(cZoneHP, true)) { double c = kv.Value / 10.0 - 273.15; if (c > 5 && c < 125 && c > zone) zone = c; }
                    if (zone < 0) foreach (KeyValuePair<string, double> kv in Valeurs(cZone, true)) { double c = kv.Value - 273.15; if (c > 5 && c < 125 && c > zone) zone = c; }
                    m.TempZone = zone;
                }
                premier = false;
            }

            string src;
            m.TempCpu = TempCpuLhm(out src);
            m.SourceCpu = src;

            // Température et ventilateur de la carte graphique
            if (adaptateurTemp == 0)
            {
                foreach (uint a in adaptateurs)
                {
                    double t = PerfGpu(a, OFFSET_TEMP);
                    if (t > 50 && t < 1500) { adaptateurTemp = a; break; }   // dixièmes de °C
                }
            }
            if (adaptateurTemp != 0)
            {
                double t = PerfGpu(adaptateurTemp, OFFSET_TEMP);
                if (t > 50 && t < 1500) m.TempGpu = t / 10.0;
                double f = PerfGpu(adaptateurTemp, OFFSET_VENTILO);
                if (f > 0 && f < 20000) m.VentiloGpu = f;
            }
            return m;
        }

        public void Dispose()
        {
            if (requete != IntPtr.Zero) { PdhCloseQuery(requete); requete = IntPtr.Zero; }
        }
    }
}
