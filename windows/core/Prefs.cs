namespace Lun;

/// Settings, by the Mac's own keys and with its defaults
/// (Sources/Search/Prefs.swift).
public sealed class Prefs
{
    internal const string File = "settings.json";
    private readonly Store? store;
    private readonly Dictionary<string, string> values;

    public Prefs(Store? store = null)
    {
        this.store = store;
        values = store?.Read<Dictionary<string, string>>(File) ?? [];
    }

    /// Nothing has been chosen here, or the file it was kept in is gone.
    public bool IsNew => values.Count == 0;

    public event Action? Changed;

    public string Look { get => Get("look", "system"); set => Set("look", value); }
    public string Engine { get => Get("engine", "google"); set => Set("engine", value); }
    public double SideWidth { get => double.TryParse(Get("sideWidth", "248"), System.Globalization.CultureInfo.InvariantCulture, out var w) ? w : 248; set => Set("sideWidth", value.ToString(System.Globalization.CultureInfo.InvariantCulture)); }
    /// Close, minimise and maximise in the column, as on the Mac, and not in
    /// Windows' own corner. Windows' alone: the Mac has no such setting.
    public bool ButtonsInColumn { get => Is("windows.buttonsInColumn", true); set => Set("windows.buttonsInColumn", value); }
    public bool Spaces { get => Is("spaces", false); set => Set("spaces", value); }
    public bool ListsPins { get => Is("pins.list", false); set => Set("pins.list", value); }
    public bool FloatingNewTab { get => Is("newtab.floating", true); set => Set("newtab.floating", value); }
    public bool RecentPlaces { get => Is("newtab.recent", true); set => Set("newtab.recent", value); }
    public bool FrontBeside { get => Is("tabs.frontBeside", true); set => Set("tabs.frontBeside", value); }
    public bool NewAfterLast { get => Is("tabs.newAfterLast", false); set => Set("tabs.newAfterLast", value); }
    public bool KeepWindow { get => Is("tabs.keepWindow", false); set => Set("tabs.keepWindow", value); }
    public bool CloseWindow { get => Is("tabs.closeWindow", false); set => Set("tabs.closeWindow", value); }
    public bool CloseGoesBack { get => Is("tabs.closeGoesBack", false); set => Set("tabs.closeGoesBack", value); }
    public bool KeepsHistory { get => Is("history.keep", true); set => Set("history.keep", value); }

    private string Get(string key, string fallback) => values.GetValueOrDefault(key, fallback);
    private bool Is(string key, bool fallback) => values.TryGetValue(key, out var v) ? v == "true" : fallback;
    private void Set(string key, bool value) => Set(key, value ? "true" : "false");

    private void Set(string key, string value)
    {
        if (values.GetValueOrDefault(key) == value) return;
        values[key] = value;
        store?.Write(File, values);
        Changed?.Invoke();
    }
}
