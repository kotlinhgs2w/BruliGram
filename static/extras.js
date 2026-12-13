"use strict";
// Profiles, gift shop and NFT market, collectible names, wallet, stories, WebRTC calls.

const AdminPanel = {
  async open() {
    const body = h("div", { class: "admin-panel" });
    const search = h("input", { placeholder: "Поиск по @username или имени", maxlength: 64 });
    const results = h("div");
    const audit = h("button", { class: "link", onclick: act(async () => {
      const data = await api("admin_audit", {});
      modal("Журнал действий", h("div", {}, data.entries.map((x) =>
        h("p", { class: "hint" }, `${new Date(x.created * 1000).toLocaleString()} · ${x.action} · user #${x.target ?? "—"} · ${x.details}`))));
    }) }, "Открыть журнал аудита");
    const render = async () => {
      const q = search.value.trim();
      if (!q) { results.replaceChildren(h("p", { class: "hint" }, "Введи имя или username для поиска.")); return; }
      const data = await api("admin_users", { q });
      results.replaceChildren(...data.users.map((u) => {
        const row = h("section", { class: "card" },
          h("b", {}, `${u.name} (@${u.login})`),
          h("p", {}, `ID ${u.id} · 🔴 ${u.bruli} Брюли · ${u.admin_role || "пользователь"}`),
          h("p", {}, u.frozen ? `Ограничен: ${u.freeze?.reason || ""}` : "Аккаунт активен"),
          h("div", { class: "actions" },
            S.me.admin_role === "owner" && h("button", { onclick: act(async () => {
              const role = prompt("Роль: admin, moderator или none", u.admin_role || "moderator");
              if (!["admin", "moderator", "none"].includes(role)) return;
              await api("admin_role", { user_id: u.id, role }); toast("Роль обновлена"); await render();
            }) }, "Изменить роль"),
            h("button", { onclick: act(async () => {
              const reason = prompt("Причина ограничения:");
              if (!reason) return;
              const mins = prompt("Длительность в минутах (пусто — бессрочно):", "60");
              const duration = mins ? Math.max(1, Number(mins)) * 60 : null;
              await api("admin_freeze", { user_id: u.id, reason, duration }); toast("Ограничение применено"); await render();
            }) }, "Ограничить"),
            h("button", { onclick: act(async () => { await api("admin_unfreeze", { user_id: u.id }); toast("Ограничение снято"); await render(); }) }, "Снять ограничение"),
            h("button", { onclick: act(async () => {
              const amount = Number(prompt("Сколько Брюли начислить?", "100"));
              if (!Number.isSafeInteger(amount) || amount <= 0) return;
              await api("admin_balance", { user_id: u.id, amount, action: "credit" }); toast("Брюли начислены"); await render();
            }) }, "Начислить Брюли"),
            h("button", { onclick: act(async () => {
              await api("admin_verify", { user_id: u.id, verified: !u.verified });
              toast("Статус верификации обновлён"); await render();
            }) }, u.verified ? "Снять верификацию" : "Подтвердить аккаунт"),
            h("button", { onclick: act(async () => {
              const badge = prompt("Название публичного значка:");
              if (!badge) return;
              await api("admin_badge", { user_id: u.id, badge });
              toast("Значок выдан"); await render();
            }) }, "Выдать значок"),
            h("button", { onclick: act(async () => {
              const kind = prompt("Тип NFT (например black_edition, fox, knight):", "black_edition");
              if (!kind) return;
              await api("admin_mint", { user_id: u.id, kind, model: 1, backdrop: 10, symbol: 7 });
              toast("Коллекционный предмет выпущен"); await render();
            }) }, "Выдать NFT"),
            h("button", { onclick: act(async () => {
              const amount = Number(prompt("Сколько Брюли списать?", "100"));
              if (!Number.isSafeInteger(amount) || amount <= 0) return;
              await api("admin_balance", { user_id: u.id, amount, action: "debit" }); toast("Брюли списаны"); await render();
            }) }, "Списать Брюли")));
        return row;
      }));
    };
    search.addEventListener("change", act(render));
    search.addEventListener("keydown", (ev) => { if (ev.key === "Enter") render(); });
    body.append(search, h("button", { class: "primary", onclick: act(render) }, "Найти"), audit, results);
    modal("Панель управления", body).classList.add("wide");
  }
};

const REL = (ts) => {
  const left = Math.max(0, ts - Date.now() / 1000);
  return left > 86400 ? `${Math.floor(left / 86400)} д ${Math.floor((left % 86400) / 3600)} ч` : `${Math.floor(left / 3600)} ч ${Math.ceil((left % 3600) / 60)} мин`;
};

const giftCard = (gift, onclick, caption) => h("button", { class: "card", onclick: act(onclick) },
  h("div", { svg: GiftArt.render(gift, 110) }), h("b", {}, gift.title), h("small", {}, caption));

const Profile = {
  async open(userId) {
    const u = await api("profile", { user_id: userId }), self = userId === S.me.id;
    const pinned = u.gifts.filter((g) => g.pinned);
    const orbit = h("div", { class: "orbit" }, avatar(u.avatar, u.name, u.id, 110), pinned.map((g, i) => {
      const angle = (i / pinned.length) * Math.PI * 2 - Math.PI / 2;
      return h("button", { class: "orbit-gift", title: g.title + (g.serial ? " #" + g.serial : ""), style: `left:${120 + Math.cos(angle) * 100 - 24}px;top:${110 + Math.sin(angle) * 86 - 24}px`, svg: GiftArt.render(g, 48), onclick: act(() => Shop.detail(g, box)) });
    }));
    const usernames = u.names.filter((n) => n.type === "username"), numbers = u.names.filter((n) => n.type === "number");
    const box = modal("Профиль",
      h("div", { class: "profile" }, orbit, h("h2", {}, u.name, wearIcon(u), u.verified ? h("span", { class: "badge", title: "Проверенный аккаунт" }, "✓") : ""),
      h("small", {}, seen(u)), u.badges?.length ? h("div", { class: "chips" }, u.badges.map((b) => h("span", { class: "chip" }, "✦ " + b))) : ""),
      h("div", { class: "info" },
        h("div", {}, h("small", {}, "Имя пользователя"), h("b", {}, "@" + u.login), usernames.map((n) => h("span", { class: "chip" }, "💠 @" + n.value))),
        numbers.length ? h("div", {}, h("small", {}, "Анонимный номер"), numbers.map((n) => h("span", { class: "chip" }, "💠 " + n.value))) : "",
        u.bio ? h("div", {}, h("small", {}, "О себе"), h("span", {}, u.bio)) : ""),
      h("div", { class: "actions" }, self ? h("button", { onclick: () => { box.close(); Profile.edit(); } }, "Изменить") : [
        h("button", { onclick: act(async () => { box.close(); await openChat((await api("open_private", { user_id: u.id })).chat_id); }) }, "Написать"),
        h("button", { onclick: act(async () => { box.close(); await Shop.open("shop", u); }) }, "Подарить"),
        h("button", { class: "danger", onclick: act(async () => { await api("block", { user_id: u.id, on: !u.blocked_by_me }); box.close(); toast(u.blocked_by_me ? "Разблокирован" : "Заблокирован"); }) }, u.blocked_by_me ? "Разблокировать" : "Заблокировать"),
      ]),
      h("h3", {}, `Подарки (${u.gifts.length})`),
      u.gifts.length ? h("div", { class: "grid" }, u.gifts.map((g) => giftCard(g, () => Shop.detail(g, box), (g.pinned ? "📌 " : "") + (g.hidden ? "🙈 " : "") + (g.serial ? "#" + g.serial : g.from ? "от " + g.from : "аноним"))))
        : h("p", { class: "hint" }, "Пока нет подарков"));
  },

  edit() {
    const box = form("Мой профиль", [["name", "Имя", S.me.name], ["bio", "О себе", S.me.bio]], (v) => api("update_profile", v));
    $(".modal-body", box).prepend(h("button", { class: "link", onclick: () => pickFile(IMAGE_TYPES.join(), async (file) => {
      await api("update_profile", { name: S.me.name, bio: S.me.bio, avatar: await upload(file, file.name) });
      toast("Фото обновлено");
    }) }, "Сменить фото"));
  },

  async chat(chatId) {
    const c = await api("chat_info", { chat_id: chatId }), admin = c.role !== "member";
    const member = (m) => h("div", { class: "chat-row", onclick: act(() => Profile.open(m.id)), oncontextmenu: admin && ((e) => menu(e, [
      c.role === "owner" && [m.role === "admin" ? "Снять админа" : "Сделать админом", async () => { await api("member", { chat_id: chatId, user_id: m.id, action: m.role === "admin" ? "member" : "admin" }); box.close(); }],
      ["Исключить", async () => { await api("member", { chat_id: chatId, user_id: m.id, action: "remove" }); box.close(); }, true],
    ])) }, avatar(m.avatar, m.name, m.id, 36), h("div", { class: "grow" }, h("b", {}, m.name), h("div", { class: "preview" }, seen(m))), h("small", {}, m.role === "member" ? "" : m.role));
    const box = modal(c.type === "channel" ? "Канал" : "Группа",
      h("div", { class: "profile" }, avatar(c.avatar, c.title, c.id, 96), h("h2", {}, c.title), h("small", {}, c.username ? "@" + c.username : "закрытый чат"), h("p", {}, c.about)),
      admin ? h("div", { class: "actions" },
        h("button", { onclick: () => { box.close(); form("Настройки", [["title", "Название", c.title], ["about", "Описание", c.about]], (v) => api("edit_chat", { chat_id: chatId, ...v })); } }, "Изменить"),
        h("button", { onclick: () => pickFile(IMAGE_TYPES.join(), async (file) => { await api("edit_chat", { chat_id: chatId, title: c.title, about: c.about, avatar: await upload(file, file.name) }); box.close(); }) }, "Фото"),
        h("button", { onclick: () => { box.close(); chatPicker("Добавить участника", (p) => api("add_members", { chat_id: chatId, members: [p.peer.id] }), (p) => p.type === "private"); } }, "Добавить")) : "",
      c.member_list.map(member));
  },
};

const Shop = {
  catalog: null,
  box: null,
  async load() { return (this.catalog = await api("gift_catalog")); },

  async open(tab = "shop", recipient = null) {
    this.box?.close();
    const body = h("div"), tabs = h("nav", { class: "tabs" });
    this.box = modal("Подарки и маркет", tabs, body);
    this.box.classList.add("wide");
    const show = act(async (name) => {
      tabs.replaceChildren(...[["shop", "Магазин Брюли"], ["market", "NFT-маркет"], ["names", "Юзы и номера"], ["wallet", "Кошелёк"]]
        .map(([id, label]) => h("button", { class: id === name ? "active" : "", onclick: () => show(id) }, label)));
      body.replaceChildren(h("p", { class: "hint" }, "Загрузка…"));
      const content = await this[name + "Tab"](recipient, () => show(name));
      body.replaceChildren(...content);
    });
    await show(tab);
  },

  async shopTab(recipient) {
    const cat = await this.load();
    const gifts = h("div", { class: "grid" }, cat.gifts.map((g) => h("button", { class: "card", disabled: g.left <= 0, onclick: () => this.send(g, recipient) },
      h("div", { svg: GiftArt.render({ kind: g.kind }, 88) }), h("b", {}, g.title), h("small", {}, `🔴 ${g.price} · ${g.left}/${g.supply}`))));
    const offers = h("div", { class: "grid" }, cat.nft_offers.map((o) => h("button", {
      class: "card", disabled: o.left <= 0, onclick: act(async () => {
        if (!confirm(`Купить ${o.title} за ${o.price} Брюли?\\nМодель: ${o.model_name}\\nФон: ${o.backdrop_name}\\nУзор: ${o.symbol_name}\\nРедкость: ${o.rarity}`)) return;
        await api("gift_purchase_nft", { kind: o.kind });
        toast("NFT добавлен в коллекцию");
        await this.open("shop", recipient);
      })
    }, h("div", { svg: GiftArt.render({ kind: o.kind, serial: 1, model: o.model, backdrop: o.backdrop, symbol: o.symbol }, 96) }),
    h("b", {}, o.title), h("small", {}, `🔴 ${o.price} · ${o.rarity}`),
    h("small", {}, `${o.model_name} · ${o.backdrop_name} · ${o.symbol_name}`),
    h("small", {}, `${o.left}/${o.supply}`))));
    return [h("p", { class: "hint" }, recipient ? `Подарок для: ${recipient.name}` : "Подарки пользователям и коллекционные NFT с фиксированными traits", ` · баланс 🔴 ${S.me.bruli ?? S.me.stars}`),
      h("h3", {}, "Подарки пользователям"), gifts,
      h("h3", {}, "Коллекционные NFT — фиксированные характеристики"), offers];
  },

  send(item, recipient) {
    const finish = (target) => form(`${item.title} → ${target.name}`, [["note", "Подпись"], ["anonymous", "Анонимно (имя видит только получатель)", false, "checkbox"]], async (v) => {
      await api("gift_send", { kind: item.kind, user_id: target.id, note: v.note, anonymous: v.anonymous });
      toast("Подарок отправлен");
      this.box?.close();
    }, `Отправить за 🔴 ${item.price}`);
    if (recipient) return finish(recipient);
    const people = [S.me, ...S.chats.filter((c) => c.type === "private").map((c) => c.peer)];
    const pick = modal("Кому?", people.map((p) => h("div", { class: "chat-row", onclick: () => { pick.close(); finish(p); } },
      avatar(p.avatar, p.name, p.id, 36), h("b", {}, p.id === S.me.id ? "Себе" : p.name))));
  },

  async marketTab() {
    await this.load();
    const { gifts } = await api("gift_market");
    return gifts.length ? [h("div", { class: "grid" }, gifts.map((g) => giftCard(g, () => this.detail(g, this.box), `#${g.serial} · 🔴 ${g.price}`)))]
      : [h("p", { class: "hint" }, "Лотов нет. Улучши подарок до коллекционного и выстави его из своего профиля.")];
  },

  async detail(gift, parent) {
    const cat = await this.load(), mine = gift.owner === S.me.id, art = h("div", { class: "big-art", svg: GiftArt.render(gift, 240) });
    const rows = [["Получен", short(gift.created)], gift.from && ["От", gift.from], gift.note && ["Подпись", gift.note], ["Тираж", String(gift.supply)]];
    if (gift.serial) {
      rows.unshift(["Редкость", gift.rarity || "Common"], ["Номер", "#" + gift.serial],
        ["Модель", GiftArt.MODELS[gift.kind][gift.model][0]],
        ["Фон", GiftArt.BACKDROPS[gift.backdrop][0]],
        ["Узор", GiftArt.SYMBOLS[gift.symbol][0]]);
    }
    const run = (method, data, again = true) => act(async () => {
      await api(method, { id: gift.id, ...data });
      box.close();
      parent?.close();
      await loadState();
      if (again) await Profile.open(S.me.id);
    });
    const button = (label, onclick, cls = "") => h("button", { class: cls, onclick }, label);
    const actions = [];
    if (mine) {
      if (!gift.serial) actions.push(button(`✨ Получить фиксированный NFT`, act(async () => {
        await api("gift_upgrade", { id: gift.id });
        art.classList.add("reveal");
        const fresh = (await api("profile", { user_id: S.me.id })).gifts.find((g) => g.id === gift.id);
        box.close();
        parent?.close();
        await this.detail(fresh);
      }), "primary"));
      if (!gift.serial && gift.from) actions.push(button(`Обменять на 🔴 ${gift.convert}`, run("gift_convert")));
      actions.push(button(gift.pinned ? "Открепить" : "📌 Закрепить в профиле", run("gift_flag", { flag: "pinned", on: !gift.pinned })));
      actions.push(button(gift.hidden ? "Показать" : "Скрыть из профиля", run("gift_flag", { flag: "hidden", on: !gift.hidden })));
      if (gift.serial) {
        const worn = S.me.wear?.id === gift.id;
        actions.push(button(worn ? "Снять статус" : "Надеть как статус", run("gift_flag", { flag: "wear", on: !worn })));
        actions.push(button("Передать", () => chatPicker("Кому передать?", (c) => run("gift_transfer", { user_id: c.peer.id }, false)(), (c) => c.type === "private")));
        actions.push(gift.price ? button(`Снять с продажи (🔴 ${gift.price})`, run("gift_sell", { price: null }))
          : button("Продать", () => form("Выставить на маркет", [["price", "Цена в Брюли", "500", "number"]], (v) => run("gift_sell", { price: Math.floor(Number(v.price)) })(), "Выставить")));
      }
    } else if (gift.price) {
      actions.push(button(`Купить за 🔴 ${gift.price}`, run("gift_buy", { price: gift.price }), "primary"));
    }
    const box = modal(gift.title + (gift.serial ? " #" + gift.serial : ""), art,
      h("table", {}, rows.filter(Boolean).map(([k, v]) => h("tr", {}, h("td", {}, k), h("td", {}, v)))), h("div", { class: "actions" }, actions));
  },

  async namesTab(_, refresh) {
    const data = await api("names");
    const call = (method, body) => act(async () => { await api(method, body); await loadState(); await refresh(); });
    const row = (n, buttons) => h("div", { class: "lot" }, h("div", { class: "grow" }, h("b", {}, (n.type === "username" ? "@" : "") + n.value),
      h("small", {}, n.auction_end ? `аукцион · ${n.top_bid ? "ставка 🔴 " + n.top_bid : "старт 🔴 " + n.price} · ещё ${REL(n.auction_end)}${n.leading ? " · ты лидируешь" : ""}`
        : n.price ? `🔴 ${n.price}` : n.mine ? (n.active ? "активен в профиле" : "не активен") : "")), buttons);
    const buttons = (n) => {
      if (n.mine) {
        if (n.price) return h("button", { onclick: call("name_sell", { id: n.id, price: null }) }, "Снять");
        return [h("button", { onclick: call("name_toggle", { id: n.id, on: !n.active }) }, n.active ? "Выключить" : "Включить"),
          h("button", { onclick: () => form("Продать " + n.value, [["price", "Цена / старт 🔴", "1000", "number"], ["hours", "Часов аукциона (0 = фикс. цена)", "0", "number"]],
            async (v) => { await call("name_sell", { id: n.id, price: Math.floor(Number(v.price)), auction_hours: Math.floor(Number(v.hours)) })(); }, "Выставить") }, "Продать")];
      }
      if (n.auction_end) {
        const min = n.top_bid ? n.top_bid + Math.max(1, Math.floor(n.top_bid / 20)) : n.price;
        return h("button", { class: "primary", onclick: () => form("Ставка за " + n.value, [["amount", `Минимум 🔴 ${min}`, String(min), "number"]],
          async (v) => { await call("name_bid", { id: n.id, amount: Math.floor(Number(v.amount)) })(); }, "Поставить") }, "Ставка");
      }
      return h("button", { class: "primary", onclick: call("name_buy", { id: n.id, price: n.price }) }, "Купить");
    };
    const lots = data.market.filter((n) => !n.mine);
    return [h("h3", {}, "Мои"), data.mine.length ? data.mine.map((n) => row(n, buttons(n))) : h("p", { class: "hint" }, "Пока ничего"),
      h("button", { class: "link", onclick: () => form("Выпустить свой юз (🔴 1000)", [["value", "username"]], async (v) => { await call("name_mint", v)(); }, "Выпустить") }, "+ Выпустить свой коллекционный username"),
      h("h3", {}, "Юзернеймы"), lots.filter((n) => n.type === "username").map((n) => row(n, buttons(n))),
      h("h3", {}, "Номера +999"), lots.filter((n) => n.type === "number").map((n) => row(n, buttons(n)))].flat();
  },

  async walletTab(_, refresh) {
    const w = await api("wallet");
    return [h("div", { class: "profile" }, h("h2", {}, "🔴 " + (w.bruli ?? w.stars)), h("small", {}, "Брюли — внутренняя игровая валюта, не деньги")),
      h("button", { class: "primary", disabled: w.next_daily > Date.now() / 1000, onclick: act(async () => { await api("daily"); await loadState(); await refresh(); }) },
        w.next_daily > Date.now() / 1000 ? "Следующий бонус через " + REL(w.next_daily) : "Получить ежедневные 🔴 500"),
      h("table", {}, w.history.map((t) => h("tr", {}, h("td", {}, t.reason), h("td", { class: t.delta > 0 ? "plus" : "minus" }, (t.delta > 0 ? "+" : "") + t.delta), h("td", {}, short(t.created)))))];
  },
};

const Stories = {
  add() {
    pickFile(IMAGE_TYPES.join(), (file) => form("Новая история (24 часа)", [["caption", "Подпись"]], async (v) => {
      await api("story_add", { file_id: await upload(file, file.name), caption: v.caption });
      await loadStories();
    }, "Опубликовать"));
  },
  show(list, index) {
    const s = list[index];
    if (!s) return;
    let timer = null;
    const next = (step) => { box.close(); this.show(list, index + step); };
    const mine = s.user.id === S.me.id;
    const box = modal(s.user.name + " · " + short(s.created), h("div", { class: "progress" }, h("i")),
      h("img", { class: "full", src: "/files/" + s.file_id, onclick: () => next(1) }), h("p", {}, s.caption),
      mine ? h("div", { class: "actions" }, h("small", {}, "Просмотров: " + s.views), h("button", { class: "danger", onclick: act(async () => { await api("story_delete", { id: s.id }); box.close(); await loadStories(); }) }, "Удалить")) : "");
    box.onclose = () => { clearTimeout(timer); loadStories().catch(() => {}); };
    timer = setTimeout(() => next(1), 6000);
    api("story_view", { id: s.id }).catch(() => {});
  },
};

function renderStories() {
  const el = $("#stories");
  if (!el) return;
  const groups = new Map();
  for (const s of S.stories) groups.set(s.user.id, [...(groups.get(s.user.id) || []), s]);
  el.replaceChildren(...[...groups.values()].map((list) => h("button", { class: "story" + (list.every((s) => s.seen) ? " seen" : ""), onclick: () => Stories.show(list, Math.max(0, list.findIndex((s) => !s.seen))) },
    avatar(list[0].user.avatar, list[0].user.name, list[0].user.id, 44), h("small", {}, list[0].user.id === S.me.id ? "Моя" : list[0].user.name))));
}

const Calls = {
  call: null,
  config: { iceServers: [{ urls: "stun:stun.l.google.com:19302" }] },

  signal(call, signal) { return api("call_signal", { to: call.peer.id, signal: { ...signal, call: call.id } }); },

  async setup(call) {
    if (!navigator.mediaDevices?.getUserMedia) throw new Error("звонки работают только на localhost или по HTTPS");
    call.stream = await navigator.mediaDevices.getUserMedia({ audio: true, video: call.video });
    if (this.call !== call) { call.stream.getTracks().forEach((t) => t.stop()); throw new Error("звонок отменён"); }
    const pc = (call.pc = new RTCPeerConnection(this.config));
    call.stream.getTracks().forEach((t) => pc.addTrack(t, call.stream));
    $("#local", call.box).srcObject = call.stream;
    pc.ontrack = (e) => { $("#remote", call.box).srcObject = e.streams[0]; };
    // candidates must not overtake the offer: the other side drops signals for a call it has not seen
    pc.onicecandidate = (e) => e.candidate && Promise.resolve(call.offered).then(() => this.signal(call, { t: "ice", candidate: e.candidate })).catch(() => {});
    pc.onconnectionstatechange = () => {
      if (pc.connectionState === "connected") { call.status.textContent = "идёт разговор"; }
      if (pc.connectionState === "failed") { toast("Соединение не установилось (за NAT нужен TURN-сервер)"); this.hangup(); }
    };
  },

  window(call, incoming) {
    const toggle = (kind) => (e) => {
      for (const t of call.stream?.getTracks().filter((t) => t.kind === kind) || []) { t.enabled = !t.enabled; e.target.classList.toggle("off", !t.enabled); }
    };
    call.status = h("small", {}, incoming ? "входящий звонок" : "вызов…");
    const accept = incoming && h("button", { class: "primary", onclick: act(async () => {
      accept.remove();
      try {
        await this.setup(call);
        await call.pc.setRemoteDescription(call.offer);
        await this.flushIce(call);
        await call.pc.setLocalDescription(await call.pc.createAnswer());
        await this.signal(call, { t: "answer", sdp: call.pc.localDescription });
        call.status.textContent = "соединение…";
      } catch (err) { this.hangup(); throw err; }
    }) }, "Принять");
    call.box = h("div", { class: "call" }, h("b", {}, call.peer.name), call.status,
      h("video", { id: "remote", autoplay: true, playsinline: true }), h("video", { id: "local", autoplay: true, playsinline: true, muted: true }),
      h("div", { class: "actions" }, accept || "", h("button", { onclick: toggle("audio") }, "🎤"), call.video ? h("button", { onclick: toggle("video") }, "🎥") : "",
        h("button", { class: "danger", onclick: () => this.hangup() }, "Завершить")));
    document.body.append(call.box);
  },

  async start(peer, video) {
    if (this.call) throw new Error("уже идёт звонок");
    const call = (this.call = { id: Date.now() + "-" + Math.random().toString(36).slice(2), peer, video, ice: [] });
    this.window(call, false);
    try {
      await this.setup(call);
      await call.pc.setLocalDescription(await call.pc.createOffer());
      call.offered = this.signal(call, { t: "offer", sdp: call.pc.localDescription, video });
      await call.offered;
    } catch (err) { this.cleanup(); throw err; }
  },

  async flushIce(call) {
    if (!call.pc?.remoteDescription) return;
    for (const candidate of call.ice.splice(0)) await call.pc.addIceCandidate(candidate).catch(() => {});
  },

  onSignal: act(async function ({ from, signal }) {
    const self = Calls, call = self.call;
    if (signal.t === "offer") {
      if (call) return api("call_signal", { to: from.id, signal: { t: "busy", call: signal.call } });
      self.call = { id: signal.call, peer: from, video: Boolean(signal.video), offer: signal.sdp, ice: [] };
      return self.window(self.call, true);
    }
    if (!call || call.id !== signal.call || call.peer.id !== from.id) return;
    if (signal.t === "answer") { await call.pc.setRemoteDescription(signal.sdp); await self.flushIce(call); }
    else if (signal.t === "ice") { call.ice.push(signal.candidate); await self.flushIce(call); }
    else { toast(signal.t === "busy" ? "Абонент занят" : "Звонок завершён"); self.cleanup(); }
  }),

  hangup() {
    if (this.call) this.signal(this.call, { t: "end" }).catch(() => {});
    this.cleanup();
  },

  cleanup() {
    const call = this.call;
    if (!call) return;
    this.call = null;
    call.stream?.getTracks().forEach((t) => t.stop());
    call.pc?.close();
    call.box.remove();
  },
};
window.addEventListener("pagehide", () => Calls.hangup());
