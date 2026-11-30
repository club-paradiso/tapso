import { useApp, useCatalog, type Appearance } from "../app/context.tsx";
import { LANGUAGE_NAMES, LANGUAGES, type Language } from "../core/i18n.ts";
import { IconTrash } from "../ui/Icons.tsx";
import { Banner } from "../ui/parts.tsx";

export function Settings() {
  const { t, language, setLanguage, appearance, setAppearance, clearJourneys, showToast } = useApp();
  const catalog = useCatalog();
  const appearances: Appearance[] = ["system", "light", "dark"];
  return (
    <>
      <h1 className="title" style={{ marginTop: 16 }}>{t("web.settings.title")}</h1>

      <h2 className="section-title"><label htmlFor="language">{t("web.settings.language")}</label></h2>
      <select id="language" className="select" value={language} onChange={(event) => setLanguage(event.target.value as Language)} style={{ width: "100%" }}>
        {LANGUAGES.map((code) => <option key={code} value={code} lang={code}>{LANGUAGE_NAMES[code]}</option>)}
      </select>

      <h2 className="section-title" id="appearance-label">{t("web.settings.appearance")}</h2>
      <div className="radio-group" role="radiogroup" aria-labelledby="appearance-label">
        {appearances.map((value) => (
          <label key={value}>
            <input type="radio" name="appearance" value={value} checked={appearance === value} onChange={() => setAppearance(value)} />
            <span>{t(`web.settings.appearance.${value}`)}</span>
          </label>
        ))}
      </div>

      <h2 className="section-title">{t("web.settings.limits")}</h2>
      <Banner tone="neutral">{t("web.settings.limits.body")}</Banner>

      <h2 className="section-title">{t("web.nav.settings")}</h2>
      <p className="fine">{t("web.settings.privacy")}</p>
      <p className="fine">{t("web.settings.data")}</p>
      <p className="fine">
        {catalog.catalog ? t("web.settings.catalog", `${catalog.catalog.catalogVersion} · ${catalog.catalog.generatedAt.slice(0, 10)}`) : t("search.catalog.loading")}
        <br />
        {t("web.settings.version", __TAPSO_RIDER_BUILD__)}
      </p>

      <div className="actions">
        <button
          type="button"
          className="button block danger"
          onClick={() => {
            clearJourneys();
            showToast(t("web.settings.forget.done"));
          }}
        >
          <IconTrash size={20} />
          {t("web.settings.forget")}
        </button>
      </div>
    </>
  );
}
