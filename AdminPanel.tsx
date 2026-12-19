import { useCallback, useEffect, useMemo, useState } from "react";
import type { FormEvent } from "react";
import { Search, ShieldCheck, TicketPlus, Users } from "lucide-react";
import { supabase } from "../lib/supabase";
import { rub } from "../lib/format";

type UserRow = {
  user_id: string;
  display_name: string;
  rank: string;
  prefix: string;
  is_banned: boolean;
  main_balance: number;
  beta_balance: number;
  created_at: string;
};

export default function AdminPanel() {
  const [users, setUsers] = useState<UserRow[]>([]);
  const [query, setQuery] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [promoCode, setPromoCode] = useState("");
  const [promoReward, setPromoReward] = useState("500");
  const [promoLimit, setPromoLimit] = useState("100");

  const load = useCallback(async () => {
    if (!supabase) return;
    const { data, error } = await supabase.rpc("admin_list_users");
    if (error) setMessage(error.message);
    else setUsers((data || []) as UserRow[]);
  }, []);

  useEffect(() => { void load(); }, [load]);

  const filtered = useMemo(() => users.filter((u) =>
    `${u.display_name} ${u.user_id}`.toLowerCase().includes(query.toLowerCase().trim())
  ), [users, query]);

  async function runAction(action: () => PromiseLike<{ error: { message: string } | null }>, success: string): Promise<boolean> {
    if (busy) return false;
    setBusy(true);
    setMessage("");
    try {
      const result = await action();
      if (result.error) { setMessage(result.error.message); return false; }
      setMessage(success);
      await load();
      return true;
    } catch {
      setMessage("Не удалось выполнить действие. Проверь подключение и повтори попытку.");
      return false;
    } finally {
      setBusy(false);
    }
  }

  async function adjust(user: UserRow, account: "main" | "beta", amount: number) {
    const reason = window.prompt("Причина изменения виртуального баланса:");
    if (reason === null) return;
    if (reason.trim().length < 3) { setMessage("Причина должна содержать минимум 3 символа."); return; }
    await runAction(
      () => supabase!.rpc("admin_adjust_demo_balance", {
        p_user_id: user.user_id, p_account_kind: account, p_amount: amount, p_reason: reason.trim()
      }),
      "Виртуальный баланс обновлён."
    );
  }

  async function editProfile(user: UserRow) {
    const nextRank = window.prompt("Новый ранг: Новичок / Прошаренный / Миллионер / VIP", user.rank);
    if (!nextRank) return;
    const nextPrefix = window.prompt("Префикс (до 20 символов):", user.prefix);
    if (nextPrefix === null) return;
    await runAction(
      () => supabase!.rpc("admin_set_profile", {
        p_user_id: user.user_id, p_rank: nextRank.trim(), p_prefix: nextPrefix.trim(), p_banned: user.is_banned
      }),
      "Профиль обновлён."
    );
  }

  async function toggleBan(user: UserRow) {
    const action = user.is_banned ? "разблокировать" : "заблокировать";
    if (!window.confirm(`Точно ${action} аккаунт ${user.display_name}?`)) return;
    await runAction(
      () => supabase!.rpc("admin_set_profile", {
        p_user_id: user.user_id, p_rank: user.rank, p_prefix: user.prefix, p_banned: !user.is_banned
      }),
      user.is_banned ? "Аккаунт разблокирован." : "Аккаунт заблокирован."
    );
  }

  async function createPromo(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || busy) return;
    const reward = Number(promoReward);
    const limit = Number(promoLimit);
    if (!/^[a-zA-Z0-9_-]{3,32}$/.test(promoCode.trim())) {
      setMessage("Код: от 3 до 32 символов, только латиница, цифры, _ и -.");
      return;
    }
    if (!Number.isFinite(reward) || reward <= 0 || reward > 1_000_000 || !Number.isInteger(limit) || limit < 1 || limit > 100_000) {
      setMessage("Проверь сумму награды и лимит активаций.");
      return;
    }
    const created = await runAction(
      () => supabase!.rpc("admin_create_promo", {
        p_code: promoCode.trim().toUpperCase(), p_reward: reward, p_limit: limit, p_expires: null
      }),
      `Промокод ${promoCode.trim().toUpperCase()} создан.`
    );
    if (created) setPromoCode("");
  }

  return <>
    <div className="page-heading">
      <div><div className="eyebrow">SECURITY & CONTROL</div><h1>Администрирование</h1><p className="muted">Все привилегированные действия проверяются сервером.</p></div>
      <span className="pill demo-pill"><ShieldCheck size={13} /> ADMIN</span>
    </div>
    {message && <div className="notice" role="status">{message}</div>}

    <section className="panel admin-summary">
      <div className="admin-summary-icon"><Users size={18} /></div>
      <div><strong>{users.length}</strong><span>Пользователей в списке</span></div>
      <div><strong>{users.filter((user) => user.is_banned).length}</strong><span>Заблокировано</span></div>
    </section>

    <section className="panel">
      <div className="panel-head"><div><div className="eyebrow">USER MANAGEMENT</div><h2>Пользователи</h2></div></div>
      <div className="searchbox admin-search"><Search size={16} /><input value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Поиск по имени или ID" /></div>
      <div className="admin-table">
        <div className="table-head admin-head"><span>Пользователь</span><span>Основной</span><span>БЕТА</span><span>Управление</span></div>
        {filtered.length ? filtered.map((user) => <div className="admin-row" key={user.user_id}>
          <div><b>{user.prefix ? `${user.prefix} ` : ""}{user.display_name}</b><small>{user.rank} · {user.user_id.slice(0, 8)}… {user.is_banned ? "· заблокирован" : ""}</small></div>
          <span>{rub(Number(user.main_balance))}</span>
          <span>{rub(Number(user.beta_balance))}</span>
          <div className="admin-actions">
            <button onClick={() => void adjust(user, "main", 1000)} disabled={busy}>+1к осн.</button>
            <button onClick={() => void adjust(user, "main", -1000)} disabled={busy}>−1к осн.</button>
            <button onClick={() => void adjust(user, "beta", 1000)} disabled={busy}>+1к БЕТА</button>
            <button onClick={() => void adjust(user, "beta", -1000)} disabled={busy}>−1к БЕТА</button>
            <button onClick={() => void editProfile(user)} disabled={busy}>Профиль</button>
            <button onClick={() => void toggleBan(user)} disabled={busy}>{user.is_banned ? "Разблок." : "Блок"}</button>
          </div>
        </div>) : <div className="empty-state">{users.length ? "Ничего не найдено" : "Пользователи не загружены"}</div>}
      </div>
    </section>

    <section className="panel promo-admin-panel">
      <div className="panel-head"><div><div className="eyebrow">REWARDS</div><h2>Создать промокод</h2></div><TicketPlus size={18} /></div>
      <form className="promo-admin-form" onSubmit={createPromo}>
        <label>Код<input value={promoCode} onChange={(event) => setPromoCode(event.target.value.toUpperCase())} maxLength={32} placeholder="TRADE-START" required /></label>
        <label>Награда, виртуальные ₽<input type="number" min="0.01" max="1000000" step="0.01" value={promoReward} onChange={(event) => setPromoReward(event.target.value)} required /></label>
        <label>Лимит активаций<input type="number" min="1" max="100000" step="1" value={promoLimit} onChange={(event) => setPromoLimit(event.target.value)} required /></label>
        <button className="primary" disabled={busy || !promoCode.trim()}>Создать код</button>
      </form>
      <p className="muted">Промокод начисляет только виртуальные средства. Срок действия можно настроить отдельно в базе данных.</p>
    </section>
  </>;
}
