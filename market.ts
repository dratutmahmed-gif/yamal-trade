import type { MarketAsset } from "../types";

// Явно синтетические котировки для учебной среды. Не являются рыночными данными.
export const assets: MarketAsset[] = [
  { symbol: "TPX", name: "Trade+ Index", price: 128.42, change: 1.24, category: "Индекс" },
  { symbol: "BTC-SIM", name: "Bitcoin (симуляция)", price: 6420000, change: 2.18, category: "Крипто" },
  { symbol: "ETH-SIM", name: "Ethereum (симуляция)", price: 218500, change: -0.74, category: "Крипто" },
  { symbol: "GOLD-SIM", name: "Gold (симуляция)", price: 6840, change: 0.32, category: "Сырьё" },
  { symbol: "USD-SIM", name: "USD/RUB (симуляция)", price: 92.4, change: -0.18, category: "Валюта" }
];
