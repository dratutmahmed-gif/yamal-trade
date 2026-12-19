import { Area, AreaChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";

const points = Array.from({ length: 28 }, (_, i) => ({
  day: `${i + 1}`,
  value: 100 + Math.sin(i / 2.8) * 4 + i * 0.42 + Math.cos(i * 1.7) * 1.3
}));

export default function ChartPanel() {
  return <section className="panel chart-panel">
    <div className="panel-head"><div><div className="eyebrow">УЧЕБНЫЙ ИНДЕКС</div><h2>Trade+ Composite</h2></div><span className="pill neutral">Синтетические данные</span></div>
    <div className="chart-value">104,82 <span className="positive">+1,24%</span></div>
    <div className="chart"><ResponsiveContainer width="100%" height="100%">
      <AreaChart data={points} margin={{ top: 8, right: 4, left: -22, bottom: 0 }}>
        <defs><linearGradient id="fillTrade" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" stopColor="#52d6a0" stopOpacity={0.28}/><stop offset="95%" stopColor="#52d6a0" stopOpacity={0}/></linearGradient></defs>
        <CartesianGrid stroke="var(--line)" strokeDasharray="3 5" vertical={false}/>
        <XAxis dataKey="day" tick={{ fill: "var(--muted)", fontSize: 10 }} axisLine={false} tickLine={false}/>
        <YAxis domain={["dataMin - 2", "dataMax + 2"]} tick={{ fill: "var(--muted)", fontSize: 10 }} axisLine={false} tickLine={false}/>
        <Tooltip contentStyle={{ background: "var(--surface-2)", border: "1px solid var(--line)", borderRadius: 10, color: "var(--text)" }}/>
        <Area type="monotone" dataKey="value" stroke="#52d6a0" strokeWidth={2} fill="url(#fillTrade)" />
      </AreaChart>
    </ResponsiveContainer></div>
  </section>;
}
