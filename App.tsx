import { useEffect, useMemo, useState } from "react";
import type { ReactNode } from "react";
import { Activity, Bell, BriefcaseBusiness, ChartNoAxesCombined, Command, LayoutDashboard, LogOut, Menu, MessageSquare, Moon, Search, Settings, Shield, Sun, Wallet, X } from "lucide-react";
import { supabase, isSupabaseConfigured } from "./lib/supabase";
import { assets } from "./data/market";
import { rub } from "./lib/format";
import type { AccountKind, Profile, Wallet as WalletType } from "./types";
import Auth from "./components/Auth";
import ChartPanel from "./components/ChartPanel";
import TradingDesk from "./components/TradingDesk";
import Community from "./components/Community";
import Promotions from "./components/Promotions";
import AdminPanel from "./components/AdminPanel";
import NotificationsPanel from "./components/NotificationsPanel";
import PortfolioPanel from "./components/PortfolioPanel";

type Section = "overview" | "markets" | "portfolio" | "community" | "promos" | "admin" | "settings" | "notifications";
const nav = [
  { id: "overview", label: "Обзор", icon: LayoutDashboard },
  { id: "markets", label: "Рынки", icon: ChartNoAxesCombined },
  { id: "portfolio", label: "Портфель", icon: BriefcaseBusiness },
  { id: "community", label: "Сообщество", icon: MessageSquare },
  { id: "promos", label: "Промокоды", icon: Command }
] as const;

export default function App() {
  const [session, setSession] = useState<any>(null);
  const [profile, setProfile] = useState<Profile | null>(null);
  const [isAdmin, setIsAdmin] = useState(false);
  const [wallets, setWallets] = useState<WalletType[]>([]);
  const [account, setAccount] = useState<AccountKind>("main");
  const [section, setSection] = useState<Section>("overview");
  const [theme, setTheme] = useState<"dark" | "light">((localStorage.getItem("tp-theme") as "dark" | "light") || "dark");
  const [loading, setLoading] = useState(true);
  const [mobileNav, setMobileNav] = useState(false);
  const [query, setQuery] = useState("");

  useEffect(() => {
    document.documentElement.dataset.theme = theme;
    localStorage.setItem("tp-theme", theme);
  }, [theme]);

  useEffect(() => {
    if (!supabase) { setLoading(false); return; }
    let alive = true;
    supabase.auth.getSession().then(({ data, error }) => {
      if (!alive) return;
      if (error) console.error("Не удалось восстановить сессию:", error.message);
      setSession(data.session);
    }).catch((error: unknown) => {
      if (alive) console.error("Ошибка подключения авторизации:", error);
    }).finally(() => { if (alive) setLoading(false); });
    const { data: listener } = supabase.auth.onAuthStateChange((_event, next) => {
      if (alive) setSession(next);
    });
    return () => { alive = false; listener.subscription.unsubscribe(); };
  }, []);

  useEffect(() => {
    if (!session?.user || !supabase) { setProfile(null); setWallets([]); setIsAdmin(false); return; }
    let alive = true;
    (async () => {
      const [p, w, role] = await Promise.all([
        supabase!.from("profiles").select("id,display_name,rank,prefix").eq("id", session.user.id).maybeSingle(),
        supabase!.from("demo_wallets").select("id,account_kind,balance,updated_at").eq("user_id", session.user.id),
        supabase!.from("user_roles").select("role").eq("user_id", session.user.id).maybeSingle()
      ]);
      if (!alive) return;
      if (p.error) console.error("Ошибка загрузки профиля:", p.error.message);
      if (w.error) console.error("Ошибка загрузки счетов:", w.error.message);
      if (role.error) console.error("Ошибка проверки роли:", role.error.message);
      setProfile(p.data ? p.data as Profile : null);
      setWallets(w.data ? w.data as WalletType[] : []);
      setIsAdmin(role.data?.role === "admin");
    })();
    return () => { alive = false; };
  }, [session]);

  const wallet = wallets.find(w => w.account_kind === account);
  const balance = wallet?.balance ?? 0;
  const filteredAssets = useMemo(() => assets.filter(a => `${a.symbol} ${a.name}`.toLowerCase().includes(query.toLowerCase())), [query]);

  async function logout() { await supabase?.auth.signOut(); }
  if (loading) return <div className="loading-screen">TRADE<span>+</span><small>Загрузка терминала…</small></div>;
  if (!isSupabaseConfigured) return <div className="setup-screen"><div className="brand large">TRADE<span>+</span></div><h1>Подключи Supabase</h1><p>Создай файл <code>.env</code> на основе <code>.env.example</code>, добавь URL проекта и публичный anon key, затем запусти проект.</p><p className="muted">Не вставляй service_role key в браузер.</p></div>;
  if (!session) return <Auth onDone={() => {}} />;

  return <div className="app-shell">
    <aside className={`sidebar ${mobileNav ? "open" : ""}`}>
      <div className="brand">TRADE<span>+</span><small>TERMINAL</small><button className="icon-btn mobile-close" onClick={() => setMobileNav(false)}><X size={18}/></button></div>
      <div className="side-label">WORKSPACE</div>
      {nav.map(item => <button key={item.id} className={`nav-item ${section === item.id ? "active" : ""}`} onClick={() => {setSection(item.id);setMobileNav(false);}}><item.icon size={17}/>{item.label}</button>)}
      <div className="side-label admin-label">ПРОФИЛЬ</div>
      <button className={`nav-item ${section === "settings" ? "active" : ""}`} onClick={() => setSection("settings")}><Settings size={17}/>Настройки</button>
      {isAdmin && <button className={`nav-item ${section === "admin" ? "active" : ""}`} onClick={() => setSection("admin")}><Shield size={17}/>Администрирование</button>}
      <div className="sidebar-bottom"><div className="status-dot"/>Система учебной торговли <span className="version">v1.0</span></div>
    </aside>
    {mobileNav && <button aria-label="Закрыть меню" className="scrim" onClick={() => setMobileNav(false)}/>}
    <main className="main-area">
      <header className="topbar">
        <button className="icon-btn mobile-menu" onClick={() => setMobileNav(true)}><Menu size={19}/></button>
        <div className="breadcrumb">Trade+ <span>/</span> {nav.find(n => n.id === section)?.label ?? (section === "admin" ? "Администрирование" : section === "notifications" ? "Уведомления" : "Настройки")}</div>
        <div className="top-actions">
          <div className="account-switch"><Wallet size={15}/><select value={account} onChange={e => setAccount(e.target.value as AccountKind)}><option value="main">Основной счёт</option><option value="beta">БЕТА-счёт</option></select></div>
          <button className="icon-btn" title="Уведомления" onClick={() => setSection("notifications")}><Bell size={17}/></button>
          <button className="icon-btn" title="Сменить тему" onClick={() => setTheme(theme === "dark" ? "light" : "dark")}>{theme === "dark" ? <Sun size={17}/> : <Moon size={17}/>}</button>
          <button className="profile-chip" onClick={logout}><span className="avatar">{(profile?.display_name || session.user.email || "T").slice(0,1).toUpperCase()}</span><span className="profile-name">{profile?.display_name || session.user.email}</span><LogOut size={15}/></button>
        </div>
      </header>

      <div className="content">
        {section === "overview" && <>
          <div className="page-heading"><div><div className="eyebrow">TRADE+ · УЧЕБНЫЙ РЕЖИМ</div><h1>Обзор рынка</h1><p className="muted">Добро пожаловать, {profile?.display_name || "трейдер"}.</p></div><span className="pill demo-pill"><Activity size={13}/> DEMO ENVIRONMENT</span></div>
          <div className="stats-grid">
            <div className="stat-card"><div className="stat-top"><span>Виртуальный баланс</span><Wallet size={16}/></div><strong>{rub(balance)}</strong><small>{account === "main" ? "Основной счёт" : "БЕТА-счёт"}</small></div>
            <div className="stat-card"><div className="stat-top"><span>Активный счёт</span><BriefcaseBusiness size={16}/></div><strong>{account === "main" ? "ОСНОВНОЙ" : "БЕТА"}</strong><small className="muted">Счета независимы друг от друга</small></div>
            <div className="stat-card"><div className="stat-top"><span>Источник котировок</span><ChartNoAxesCombined size={16}/></div><strong>SIMULATED</strong><small className="muted">Только синтетические данные</small></div>
          </div>
          <div className="dashboard-grid"><ChartPanel/><section className="panel watch-panel"><div className="panel-head"><div><div className="eyebrow">WATCHLIST</div><h2>Избранное</h2></div><button className="text-button" onClick={() => setSection("markets")}>Все рынки</button></div>
            {assets.slice(0,4).map(a => <div className="watch-row" key={a.symbol}><div><b>{a.symbol}</b><small>{a.name}</small></div><div className="watch-price"><b>{rub(a.price)}</b><small className={a.change >= 0 ? "positive" : "negative"}>{a.change > 0 ? "+" : ""}{a.change.toFixed(2)}%</small></div></div>)}
          </section></div>
          <section className="panel"><div className="panel-head"><div><div className="eyebrow">ACTIVITY</div><h2>Последние действия</h2></div></div><div className="empty-state"><Activity size={20}/><span>Операций пока нет</span><small>Учебные операции появятся здесь после открытия позиции.</small></div></section>
        </>}
        {section === "markets" && <><div className="page-heading"><div><div className="eyebrow">MARKET WATCH</div><h1>Рынки</h1><p className="muted">Котировки в этом разделе синтетические и предназначены только для обучения.</p></div></div><div className="searchbox"><Search size={16}/><input value={query} onChange={e => setQuery(e.target.value)} placeholder="Поиск инструмента…"/></div><section className="panel market-table"><div className="table-head"><span>Инструмент</span><span>Цена</span><span>Изменение</span><span>Тип</span></div>{filteredAssets.map(a => <div className="market-row" key={a.symbol}><div><b>{a.symbol}</b><small>{a.name}</small></div><b>{rub(a.price)}</b><span className={a.change >= 0 ? "positive" : "negative"}>{a.change > 0 ? "+" : ""}{a.change.toFixed(2)}%</span><span className="muted">{a.category}</span></div>)}</section><TradingDesk account={account} onRefresh={async () => { const {data}=await supabase!.from("demo_wallets").select("id,account_kind,balance,updated_at").eq("user_id",session.user.id); if(data) setWallets(data as WalletType[]); }}/></>}
        {section === "portfolio" && <PortfolioPanel account={account} onRefresh={async () => { const {data}=await supabase!.from("demo_wallets").select("id,account_kind,balance,updated_at").eq("user_id",session.user.id); if(data) setWallets(data as WalletType[]); }}/ >}
        {section === "community" && <Community/>}
        {section === "promos" && <Promotions account={account} onRefresh={async () => { const {data}=await supabase!.from("demo_wallets").select("id,account_kind,balance,updated_at").eq("user_id",session.user.id); if(data) setWallets(data as WalletType[]); }}/ >}
        {section === "admin" && <AdminPanel/>}
        {section === "settings" && <Placeholder icon={<Settings/>} title="Настройки" desc="Тема интерфейса сохраняется на этом устройстве. Профиль и настройки аккаунта хранятся в Supabase."/>}
        {section === "notifications" && <NotificationsPanel/>}
        <footer>Trade+ Terminal <span>•</span> Учебная среда — все балансы виртуальные</footer>
      </div>
    </main>
  </div>;
}

function Placeholder({ icon, title, desc }: { icon: ReactNode; title: string; desc: string }) {
  return <><div className="page-heading"><div><div className="eyebrow">TRADE+ WORKSPACE</div><h1>{title}</h1></div></div><section className="panel empty-panel"><div className="placeholder-icon">{icon}</div><h2>{title}</h2><p className="muted">{desc}</p></section></>;
}
