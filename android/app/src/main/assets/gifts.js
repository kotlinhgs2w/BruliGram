"use strict";
// Original procedural NFT art. Indices must stay in step with the weight lists in server.py.
const GiftArt = (() => {
  // per kind: 5 models as [name, light, mid, dark, accent]
  const MODELS = {
    star: [["Полдень", "#fff6b0", "#ffc31f", "#c77700", "#ff7a3d"], ["Сириус", "#e3f6ff", "#6cc6ff", "#1c5fb8", "#bfe9ff"],
      ["Пульсар", "#ffd6f4", "#ff5fc4", "#9a1670", "#7cf9ff"], ["Затмение", "#8f86b8", "#3d3566", "#151028", "#ffcf4d"],
      ["Сверхновая", "#ffffff", "#7dffd4", "#8a3dff", "#ff4fa3"]],
    heart: [["Рубин", "#ff9aa8", "#f0324f", "#8e0b24", "#ffd1d8"], ["Лёд", "#effcff", "#8bdcf5", "#26799c", "#ffffff"],
      ["Малахит", "#b8ffd6", "#22b573", "#0a5c3a", "#eaffd0"], ["Обсидиан", "#8a8f9c", "#2f323c", "#0b0c10", "#ff3b57"],
      ["Призма", "#fff3c4", "#ff6ad5", "#4b4bff", "#6bfff0"]],
    cake: [["Клубника", "#ffd9e4", "#ff7fa3", "#b83a62", "#e8203c"], ["Шоколад", "#d6a77a", "#8a5232", "#4a2614", "#fff0d9"],
      ["Матча", "#eaf7c8", "#9cc95a", "#587d27", "#ff9f43"], ["Черничный", "#d8d2ff", "#7d6ce0", "#362a8c", "#ffe066"],
      ["Золотой", "#fff4bd", "#f0b822", "#8f6200", "#ff4d6d"]],
    potion: [["Мана", "#bfe3ff", "#3d8bff", "#123c99", "#e6f4ff"], ["Здоровье", "#ffc2b5", "#ff4a36", "#8f1204", "#ffe9e4"],
      ["Яд", "#e2ffb0", "#7ed321", "#2f6b00", "#f4ffd9"], ["Туман", "#f1dcff", "#a84ce8", "#4c1478", "#ffd9fb"],
      ["Эликсир звёзд", "#fff7c9", "#ffb100", "#a44d00", "#9dfcff"]],
    rocket: [["Пионер", "#ffffff", "#d6dbe6", "#7b8499", "#ff5440"], ["Марс", "#ffd0b0", "#ef6a32", "#8d2a0b", "#3c4a66"],
      ["Стелс", "#8c93a8", "#3a4054", "#121521", "#36e0c2"], ["Конфетти", "#fff0fb", "#ff8bd0", "#a42a86", "#47c8ff"],
      ["Золотой рейс", "#fff3b8", "#e9b01c", "#835b00", "#7d3cff"]],
    lantern: [["Тёплый", "#fff2b0", "#ff9a2e", "#a83c00", "#6a3b1f"], ["Нефрит", "#d8ffe9", "#3fd89a", "#0f7050", "#274b3e"],
      ["Сакура", "#fff0f5", "#ff8fb8", "#b02e63", "#5b2a45"], ["Бездна", "#bcd4ff", "#4f6bff", "#14186b", "#1c2036"],
      ["Феникс", "#fffbe0", "#ff5a1f", "#8b0030", "#e8b93c"]],
    cat: [["Рыжик", "#ffd49a", "#f08c2e", "#9c4a08", "#fff3e0"], ["Дымок", "#dfe4ee", "#8d97ab", "#464e61", "#ffffff"],
      ["Хакер", "#6a7280", "#272c36", "#0c0e13", "#39ff88"], ["Космонавт", "#fff6e8", "#f3d6b3", "#9c7650", "#58a6ff"],
      ["Неон", "#c8fffb", "#25d9e8", "#6a1fb0", "#ff3fd0"]],
    crystal: [["Кварц", "#ffffff", "#c6d7f5", "#6279a8", "#e9f1ff"], ["Аметист", "#e9ccff", "#9b4de0", "#451277", "#ffd6fb"],
      ["Изумруд", "#c9ffe0", "#12bd73", "#04563a", "#e6fff0"], ["Янтарь", "#fff0bd", "#f59b0b", "#8a4300", "#fff6d9"],
      ["Антиматерия", "#9dfff4", "#3b2fd6", "#09061f", "#ff4fd8"]],
    planet: [["Газовый гигант", "#ffe3b8", "#d98b4a", "#7a3f18", "#fff0d2"], ["Океания", "#bdf0ff", "#2299dd", "#0a3f7a", "#7dffa8"],
      ["Вулкан", "#ffb38a", "#c9331a", "#3b0a05", "#ffcc33"], ["Ледяная", "#ffffff", "#9fd0ee", "#45729c", "#d8f3ff"],
      ["Сингулярность", "#c9a6ff", "#2b1457", "#030108", "#ff9d3c"]],
    crown: [["Латунь", "#ffe9a8", "#d49b27", "#7d5200", "#e0334c"], ["Серебро", "#ffffff", "#bcc6d6", "#667186", "#2f7bff"],
      ["Роза", "#ffe3e0", "#ee9d92", "#9a4a45", "#8b2fd6"], ["Чёрное золото", "#7c7466", "#2b2620", "#0b0906", "#ffcc4a"],
      ["Император", "#fffbd6", "#ffc400", "#8c4d00", "#18e3c8"]],
  };

  const EXTRA_MODELS = {
    fox: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    knight: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    bear: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    owl: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    robot: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    clover: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    raven: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    prince: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    mask: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    whale: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    bunny: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    guardian: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    compass: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    panther: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    phoenix: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    butterfly: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    elephant: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    ghost: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    mushroom: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
    bruli_dragon: [["Рубин", "#ffd0d8", "#e32d54", "#760d2a", "#fff0a8"], ["Обсидиан", "#777d8a", "#252a35", "#080a10", "#ff466b"], ["Золото", "#fff1b0", "#d9a51c", "#785000", "#fff9db"], ["Сапфир", "#d2eaff", "#347ed0", "#123a79", "#a9f6ff"], ["Изумруд", "#d2ffe3", "#20ad70", "#07563b", "#eaffb0"]],
  };
  EXTRA_MODELS.black_edition = [["Чёрная корона", "#54565d", "#17191f", "#030407", "#d9dce6"],
    ["Обсидиановый трон", "#444750", "#111319", "#020306", "#b9c1d5"],
    ["Ночная призма", "#51536a", "#171629", "#03020a", "#a9a0ff"],
    ["Графитовый реликт", "#6a6d75", "#25272e", "#08090d", "#c5cad6"],
    ["Тёмный бриллиант", "#5a626b", "#1a222b", "#020508", "#d2eaff"]];
  Object.assign(MODELS, EXTRA_MODELS);
  const BACKDROPS = [["Графит", "#5a6272", "#23272f"], ["Лазурь", "#5db8ff", "#1b4fa8"], ["Мята", "#6fe0bd", "#11735f"],
    ["Закат", "#ffa06b", "#a52f63"], ["Лаванда", "#b9a2ff", "#4e338f"], ["Вишня", "#ff6f86", "#6e0c30"],
    ["Тайга", "#7fb069", "#1e3d24"], ["Полночь", "#3d4a9c", "#0a0c24"], ["Золото", "#ffd56a", "#8a5700"],
    ["Аврора", "#4dffd2", "#4a1a8c"],
    ["Onyx", "#454955", "#08090d"],
    ["Crimson", "#ff5b73", "#590b22"],
    ["Orange", "#ffb15e", "#8e350e"],
    ["Midnight", "#4b5a9a", "#080d28"],
    ["Rosewood", "#d17b91", "#4b172d"],
    ["Burgundy", "#9d3156", "#31091c"],
    ["Cappuccino", "#d8b38b", "#59402d"],
    ["Deep Cyan", "#50dce8", "#064b66"],
    ["Jade", "#70d6a5", "#0b5544"],
    ["Silver", "#e0e7f2", "#596477"],
    ["Aurora", "#6cf6d2", "#45206f"],
    ["Rose", "#ffb6d3", "#7d2c61"],
    ["Cobalt", "#6397ff", "#172d72"],
    ["Pearl", "#fff4df", "#827c9c"],
    ["Obsidian", "#777985", "#050608"],
    ["Copper", "#e59b69", "#63311e"],
    ["Iris", "#b99bff", "#35206f"],
    ["Glacier", "#b8f5ff", "#276a91"],
    ["Moss", "#a7bd76", "#30451d"],
    ["Prism", "#ff9de1", "#3327a1"]];
  const SYMBOLS = [["Искры", "M0-8 2-2 8 0 2 2 0 8-2 2-8 0-2-2Z"], ["Орбиты", "M-8 0a8 4 0 1 0 16 0a8 4 0 1 0-16 0M-2 0a2 2 0 1 0 4 0a2 2 0 1 0-4 0"],
    ["Капли", "M0-8C5-1 6 2 6 3a6 6 0 0 1-12 0C-6 2-5-1 0-8Z"], ["Ромбы", "M0-8 6 0 0 8-6 0Z"],
    ["Луны", "M3-7a8 8 0 1 0 0 14A6 7 0 0 1 3-7Z"], ["Молнии", "M2-9-5 1H0L-2 9 6-2H1Z"],
    ["Кольца", "M-7 0a7 7 0 1 0 14 0a7 7 0 1 0-14 0M-4 0a4 4 0 1 1 8 0a4 4 0 1 1-8 0"],
    ["Короны", "M-8 5-9-5-4 0 0-8 4 0 9-5 8 5Z"],
    ["Звёздная пыль", "M0-9 2-2 9 0 2 2 0 9-2 2-9 0-2-2Z"],
    ["Кристаллы", "M0-10 7 0 0 10-7 0Z"],
    ["Волны", "M-9-3q9-8 18 0m-18 6q9-8 18 0"],
    ["Пульс", "M-9 0h5l3-7 4 14 3-7h3"],
    ["Соты", "M-6-4 0-8 6-4 6 4 0 8-6 4Z"],
    ["Лепестки", "M0-9Q8-4 0 0Q-8-4 0-9Zm0 9Q8 4 0 9Q-8 4 0 0Z"],
    ["Кометы", "M-8 5 5-8 8-5-5 8Z"],
    ["Мозаика", "M-8-8h7v7h-7Zm9 0h7v7H1Zm-9 9h7v7h-7Zm9 0h7v7H1Z"],
    ["Спирали", "M0-8a8 8 0 1 1-8 8q0-5 5-5"],
    ["Лучи", "M0-9 2-2 9 0 2 2 0 9-2 2-9 0-2-2Z"],
    ["Листья", "M-8 5Q-8-8 8-8 8 8-8 5Z"],
    ["Песочные часы", "M-7-8h14L2 0l5 8H-7l5-8Z"],
    ["Снежинки", "M0-9v18m-8-14 16 10m0-10L-8 5"],
    ["Кольца планет", "M-9 0a9 4 0 1 0 18 0a9 4 0 1 0-18 0"],
    ["Перо", "M-7 8Q-4-8 8-8 8 4-7 8Z"],
    ["Молекулы", "M-6-6 6 6m0-12L-6 6"],
    ["Геометрия", "M0-9 8-4 5 7-5 7-8-4Z"],
    ["Руны", "M-5-8v16m10-16v16m-10-8h10"],
    ["Искривления", "M-9-4q9-8 18 0t0 8q-9 8-18 0"],
    ["Знаки орбиты", "M0-8a8 8 0 1 0 0 16a8 8 0 1 0 0-16"],
    ["Коронный узор", "M-8 5-9-5-4 0 0-8 4 0 9-5 8 5Z"],
    ["Кристальная сетка", "M0-9 8-4 8 4 0 9-8 4-8-4Z"]];

  let uid = 0;
  const spark = (x, y, s, fill = "#fff") =>
    `<path class="tw" transform="translate(${x} ${y}) scale(${s})" fill="${fill}" d="M0-8 2-2 8 0 2 2 0 8-2 2-8 0-2-2Z"/>`;

  // each shape receives {g: main gradient, l, m, d, a: colours, i: model index}
  const SHAPES = {
    star: (c) => `<path d="M100 26 121 73l51 6-38 35 10 51-44-26-44 26 10-51-38-35 51-6Z" fill="${c.g}" stroke="${c.d}" stroke-width="6" stroke-linejoin="round"/>
      <path d="M100 42 113 78 100 104 87 78Z" fill="#fff" opacity=".35"/>
      <circle cx="84" cy="100" r="7" fill="${c.d}"/><circle cx="116" cy="100" r="7" fill="${c.d}"/>
      <path d="M86 118q14 12 28 0" fill="none" stroke="${c.d}" stroke-width="6" stroke-linecap="round"/>`,
    heart: (c) => `<path d="M100 170C40 128 28 100 28 76c0-24 18-40 40-40 14 0 25 7 32 19 7-12 18-19 32-19 22 0 40 16 40 40 0 24-12 52-72 94Z" fill="${c.g}" stroke="${c.d}" stroke-width="5"/>
      <path d="M52 62q8-16 26-14" fill="none" stroke="#fff" stroke-width="10" stroke-linecap="round" opacity=".7"/>
      <path d="M100 60 128 88 100 160 72 88Z" fill="${c.a}" opacity=".22"/><path d="M72 88h56" stroke="#fff" opacity=".35" stroke-width="2"/>`,
    cake: (c) => `<ellipse cx="100" cy="164" rx="76" ry="14" fill="#000" opacity=".18"/>
      <path d="M36 104v44c0 12 29 20 64 20s64-8 64-20v-44Z" fill="${c.g}"/><ellipse cx="100" cy="104" rx="64" ry="20" fill="${c.l}"/>
      <path d="M36 104c4 22 12 22 18 6 4 26 18 28 22 6 8 20 16 18 20 2 6 28 20 26 24 2 6 18 16 18 20-2 8 22 20 14 24-14 0 11-29 20-64 20s-64-9-64-20Z" fill="${c.l}"/>
      <rect x="94" y="56" width="12" height="46" rx="5" fill="${c.a}"/><path d="M100 26c12 14 12 28 0 28s-12-14 0-28Z" fill="#ffd23f" class="tw"/>
      <circle cx="66" cy="102" r="8" fill="${c.a}"/><circle cx="136" cy="102" r="8" fill="${c.a}"/>`,
    potion: (c) => `<path d="M82 46h36v34c24 10 40 30 40 52 0 28-26 44-58 44s-58-16-58-44c0-22 16-42 40-52Z" fill="#fff" opacity=".22" stroke="${c.l}" stroke-width="5"/>
      <path d="M48 122q26-14 52 0t52 0c3 4 3 7 3 10 0 26-24 40-55 40s-55-14-55-40Z" fill="${c.g}"/>
      <rect x="76" y="30" width="48" height="20" rx="7" fill="#a8723f" stroke="#6b431f" stroke-width="4"/>
      <circle cx="82" cy="146" r="9" fill="${c.a}" opacity=".7" class="tw"/><circle cx="112" cy="134" r="5" fill="${c.a}" opacity=".8" class="tw"/><circle cx="122" cy="154" r="6" fill="${c.a}" opacity=".6"/>
      <path d="M58 128q2-24 24-36" fill="none" stroke="#fff" stroke-width="8" stroke-linecap="round" opacity=".6"/>`,
    rocket: (c) => `<g transform="rotate(35 100 100)"><path class="tw" d="M82 148q18 62 36 0Z" fill="#ffb02e"/><path d="M90 148q10 36 20 0Z" fill="#fff3a0"/>
      <path d="M72 108 46 150v12l30-12Zm56 0 26 42v12l-30-12Z" fill="${c.a}"/>
      <path d="M100 18c26 22 36 54 32 92l-8 40H76l-8-40c-4-38 6-70 32-92Z" fill="${c.g}" stroke="${c.d}" stroke-width="4"/>
      <path d="M100 18c12 10 20 22 25 36H75c5-14 13-26 25-36Z" fill="${c.a}"/>
      <circle cx="100" cy="86" r="19" fill="#8fe0ff" stroke="${c.d}" stroke-width="6"/><path d="M89 82q4-9 13-9" fill="none" stroke="#fff" stroke-width="4" stroke-linecap="round"/></g>`,
    lantern: (c) => `<path d="M100 14v22" stroke="${c.a}" stroke-width="5"/><circle cx="100" cy="100" r="66" fill="${c.m}" opacity=".25" class="tw"/>
      <rect x="70" y="34" width="60" height="16" rx="5" fill="${c.a}"/><path d="M72 48c-34 24-34 80 0 104h56c34-24 34-80 0-104Z" fill="${c.g}" stroke="${c.d}" stroke-width="4"/>
      <path d="M100 48v104M82 49c-16 28-16 74 0 102M118 49c16 28 16 74 0 102" fill="none" stroke="${c.d}" stroke-width="3" opacity=".55"/>
      <ellipse cx="100" cy="100" rx="16" ry="26" fill="#fffbe0" opacity=".85" class="tw"/>
      <rect x="70" y="150" width="60" height="14" rx="5" fill="${c.a}"/><path d="M90 164v22M100 164v28M110 164v22" stroke="${c.m}" stroke-width="4" stroke-linecap="round"/>`,
    cat: (c) => `<path d="M46 92 40 30l40 26q20-6 40 0l40-26-6 62c8 12 10 24 8 36-6 30-32 44-62 44s-56-14-62-44c-2-12 0-24 8-36Z" fill="${c.g}" stroke="${c.d}" stroke-width="5" stroke-linejoin="round"/>
      <path d="m50 46 3 30 18-16Zm100 0-3 30-18-16Z" fill="#ff9db0"/><ellipse cx="100" cy="134" rx="30" ry="22" fill="${c.a}" opacity=".85"/>
      <ellipse cx="74" cy="102" rx="12" ry="15" fill="#fff"/><ellipse cx="126" cy="102" rx="12" ry="15" fill="#fff"/>
      <circle cx="76" cy="105" r="8" fill="#171a22"/><circle cx="124" cy="105" r="8" fill="#171a22"/><circle cx="79" cy="101" r="3" fill="#fff"/><circle cx="127" cy="101" r="3" fill="#fff"/>
      <path d="m93 122 7 7 7-7Zm7 7q-2 12-14 9m14-9q2 12 14 9" fill="#e4536f" stroke="${c.d}" stroke-width="3" stroke-linecap="round"/>
      <path d="M68 130 30 124m38 16-34 8m98-18 38-6m-38 16 34 8" stroke="${c.d}" stroke-width="2.5" stroke-linecap="round" opacity=".7"/>
      ${c.i === 2 ? `<path d="M56 90h36v22H62Zm52 0h36l-6 22h-30Zm-16 8h16" fill="#0c0e13" stroke="${c.a === "#39ff88" ? c.a : "#39ff88"}" stroke-width="4"/>` : ""}
      ${c.i === 3 ? `<circle cx="100" cy="102" r="86" fill="#9fd8ff" opacity=".16" stroke="#e8f6ff" stroke-width="7"/><path d="M42 62q20-32 56-36" fill="none" stroke="#fff" stroke-width="7" stroke-linecap="round" opacity=".7"/>` : ""}`,
    crystal: (c) => `<ellipse cx="100" cy="172" rx="62" ry="10" fill="#000" opacity=".2"/>
      <path d="m52 96 18-30 18 30v66l-18 8-18-8Z" fill="${c.g}" stroke="${c.d}" stroke-width="3"/><path d="m116 108 20-28 18 28v54l-18 8-20-8Z" fill="${c.g}" stroke="${c.d}" stroke-width="3"/>
      <path d="m74 62 28-44 28 44v104l-28 12-28-12Z" fill="${c.g}" stroke="${c.d}" stroke-width="4" stroke-linejoin="round"/>
      <path d="m74 62 28 16 28-16M102 78v100" fill="none" stroke="${c.l}" stroke-width="3" opacity=".8"/><path d="m102 18-28 44 28 16Z" fill="#fff" opacity=".45"/>
      <path d="M84 84v62" stroke="${c.a}" stroke-width="7" stroke-linecap="round" opacity=".7"/>${spark(126, 52, 1.6)}`,
    planet: (c) => `<path d="M24 118c-6 14 24 22 68 14s86-28 88-44c1-8-8-12-24-12" fill="none" stroke="${c.a}" stroke-width="9" opacity=".45"/>
      <circle cx="100" cy="100" r="58" fill="${c.g}"/>
      <path d="M48 76q48 20 108-4M43 104q56 18 114-6M56 134q42 12 88-8" fill="none" stroke="${c.a}" stroke-width="8" opacity=".38" stroke-linecap="round"/>
      <circle cx="78" cy="90" r="9" fill="${c.d}" opacity=".35"/><circle cx="122" cy="122" r="6" fill="${c.d}" opacity=".35"/>
      <path d="M156 76c16 0 25 4 24 12-2 16-44 36-88 44s-74 0-68-14" fill="none" stroke="${c.a}" stroke-width="9" stroke-linecap="round"/>`,
    crown: (c) => `<ellipse cx="100" cy="168" rx="70" ry="10" fill="#000" opacity=".2"/>
      <path d="m34 62 36 34 30-58 30 58 36-34-14 86H48Z" fill="${c.g}" stroke="${c.d}" stroke-width="5" stroke-linejoin="round"/>
      <rect x="45" y="136" width="110" height="24" rx="8" fill="${c.g}" stroke="${c.d}" stroke-width="4"/>
      <circle cx="34" cy="60" r="10" fill="${c.l}" stroke="${c.d}" stroke-width="3"/><circle cx="100" cy="36" r="11" fill="${c.l}" stroke="${c.d}" stroke-width="3"/><circle cx="166" cy="60" r="10" fill="${c.l}" stroke="${c.d}" stroke-width="3"/>
      <path d="m100 90 15 20-15 20-15-20Z" fill="${c.a}" stroke="#fff" stroke-width="2"/><circle cx="70" cy="148" r="6" fill="${c.a}"/><circle cx="100" cy="148" r="6" fill="${c.a}"/><circle cx="130" cy="148" r="6" fill="${c.a}"/>
      <path d="m55 88 10 44" stroke="#fff" stroke-width="7" stroke-linecap="round" opacity=".45"/>`,
    black_edition: (c) => `<ellipse cx="100" cy="174" rx="74" ry="12" fill="#000" opacity=".8"/><path d="M42 130h116l-12 30H54Z" fill="#08090d" stroke="${c.a}" stroke-width="3"/><path d="m44 80 28 20 28-52 28 52 28-20-10 56H54Z" fill="${c.g}" stroke="${c.a}" stroke-width="5"/><path d="M54 132h92" stroke="#fff" opacity=".16" stroke-width="3"/><path d="M100 48v-22" stroke="${c.a}" stroke-width="3" opacity=".9"/>`,
    fox: (c) => `<path d="M38 74 48 22 86 48Q100 42 114 48l38-26 10 52q18 24 4 54-16 34-66 34t-66-34Q24 98 38 74Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="m48 34 8 34 22-12Zm104 0-8 34-22-12Z" fill="${c.a}"/><path d="M100 78 80 110l20 30 20-30Z" fill="${c.l}"/><circle cx="76" cy="94" r="6" fill="${c.d}"/><circle cx="124" cy="94" r="6" fill="${c.d}"/>`,
    knight: (c) => `<path d="M100 20 130 44 156 36 146 72 166 100 142 122 150 160 112 150 100 178 88 150 50 160 58 122 34 100 54 72 44 36 70 44Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="m62 78-36-24 12 54 30 14m70-44 36-24-12 54-30 14" fill="${c.a}" stroke="${c.d}" stroke-width="5"/><path d="m78 104 22 18 22-18-8 36h-28Z" fill="${c.l}"/><path d="m84 54 16-28 16 28" fill="none" stroke="${c.a}" stroke-width="8"/>`,
    bear: (c) => `<circle cx="58" cy="58" r="25" fill="${c.g}" stroke="${c.d}" stroke-width="5"/><circle cx="142" cy="58" r="25" fill="${c.g}" stroke="${c.d}" stroke-width="5"/><path d="M44 88Q46 48 100 48t56 40l-8 58q-48 38-96 0Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><ellipse cx="100" cy="118" rx="32" ry="25" fill="${c.l}"/><circle cx="78" cy="94" r="6" fill="${c.d}"/><circle cx="122" cy="94" r="6" fill="${c.d}"/><ellipse cx="100" cy="112" rx="8" ry="6" fill="${c.d}"/>`,
    owl: (c) => `<path d="M34 82 28 34 70 54Q100 36 130 54l42-20-6 48q8 60-66 92Q26 142 34 82Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M48 92Q48 62 78 70t22 32q-18 28-42 8Zm104 0q0-30-30-22t-22 32q18 28 42 8Z" fill="${c.l}" stroke="${c.d}" stroke-width="4"/><circle cx="76" cy="94" r="9" fill="${c.a}"/><circle cx="124" cy="94" r="9" fill="${c.a}"/><path d="m92 112 8 18 8-18Z" fill="${c.a}"/>`,
    robot: (c) => `<rect x="48" y="46" width="104" height="112" rx="24" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M100 46V24m-12 0h24" stroke="${c.a}" stroke-width="7" stroke-linecap="round"/><rect x="62" y="72" width="76" height="42" rx="12" fill="${c.d}"/><circle cx="82" cy="92" r="8" fill="${c.a}"/><circle cx="118" cy="92" r="8" fill="${c.a}"/><path d="M82 132h36M38 84H48m104 0h10M70 158v18m60-18v18" stroke="${c.a}" stroke-width="7" stroke-linecap="round"/>`,
    clover: (c) => `<path d="M100 90C56 88 46 58 64 42 82 26 104 40 100 72 96 40 118 26 136 42 154 58 144 88 100 90 144 86 160 108 146 128 132 148 104 136 100 102 96 136 68 148 54 128 40 108 56 86 100 90Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M100 104Q96 146 74 176" fill="none" stroke="${c.a}" stroke-width="10" stroke-linecap="round"/>`,
    raven: (c) => `<path d="M42 146Q20 78 76 46L100 22 122 48Q174 66 156 130l-34 34-44-8Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="m116 80 58 16-48 18Z" fill="${c.a}"/><path d="M54 124 22 164l66-20 34 22 30-42-34 8-30-16Z" fill="${c.d}"/><circle cx="118" cy="76" r="7" fill="${c.l}"/>`,
    prince: (c) => `<path d="M52 72 68 34 100 58 132 34 148 72 138 150H62Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M62 72h76l-8 62H70Z" fill="${c.l}"/><path d="M82 36 100 18 118 36 100 54Z" fill="${c.a}" stroke="${c.d}" stroke-width="4"/><path d="M76 98h48M82 120h36" stroke="${c.d}" stroke-width="6" stroke-linecap="round"/>`,
    mask: (c) => `<path d="M34 62Q100 16 166 62L150 138Q100 178 50 138Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M44 78Q70 58 92 84L84 108Q62 94 44 104Zm112 0q-26-20-48 6l8 24q22-14 40-4Z" fill="${c.d}"/><path d="M92 112 100 144 108 112" fill="${c.a}"/><path d="M54 66 70 42m76 24-16-24" stroke="${c.l}" stroke-width="8"/>`,
    whale: (c) => `<path d="M28 104Q40 52 106 54q44 0 58 36l24-24-4 52-28-10q-22 42-78 36Q32 140 28 104Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M68 126q30 22 66 0" fill="none" stroke="${c.a}" stroke-width="8"/><circle cx="132" cy="86" r="6" fill="${c.d}"/><path d="M86 54q-6-20 12-28 18 8 12 28" fill="none" stroke="${c.l}" stroke-width="7"/>`,
    bunny: (c) => `<path d="M66 74Q38 8 62 12q26 0 30 62m16 0q4-62 30-62 24 0  -4 62" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><ellipse cx="100" cy="116" rx="58" ry="56" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><circle cx="80" cy="108" r="6" fill="${c.d}"/><circle cx="120" cy="108" r="6" fill="${c.d}"/><path d="M92 128q8 8 16 0m-8 0v12" fill="none" stroke="${c.a}" stroke-width="5" stroke-linecap="round"/>`,
    guardian: (c) => `<path d="M100 18 154 48v54q-6 46-54 78-48-32-54-78V48Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="m100 44 34 20v38q-4 28-34 48-30-20-34-48V64Z" fill="${c.l}"/><path d="m78 88 22 14 22-14-10 34H88Z" fill="${c.a}"/><path d="M100 18v26" stroke="${c.a}" stroke-width="7"/>`,
    compass: (c) => `<circle cx="100" cy="100" r="72" fill="${c.g}" stroke="${c.d}" stroke-width="7"/><circle cx="100" cy="100" r="54" fill="none" stroke="${c.a}" stroke-width="4"/><path d="m100 38 18 58-18 66-18-66Z" fill="${c.a}" stroke="${c.d}" stroke-width="4"/><path d="m100 38 18 58-18 10Z" fill="${c.l}"/><circle cx="100" cy="100" r="8" fill="${c.d}"/>`,
    panther: (c) => `<path d="M38 70 58 36l26 22q16-8 32 0l26-22 20 34q12 60-62 102Q26 130 38 70Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M62 92q18-20 38 0-20 18-38 0m38 0q20-20 38 0-20 18-38 0" fill="${c.a}"/><path d="M88 122h24l-12 12Z" fill="${c.l}"/><path d="M50 132 22 154m128-22 28 22" stroke="${c.d}" stroke-width="8" stroke-linecap="round"/>`,
    phoenix: (c) => `<path d="M100 18Q142 50 124 88q38-12 54-42 8 68-40 92 20 18 40 18-42 34-78 4-36 30-78-4 20 0 40-18Q14 114 22 46q16 30 54 42Q58 50 100 18Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M100 54 82 104l18 42 18-42Z" fill="${c.a}"/><path d="M100 18v34" stroke="${c.l}" stroke-width="8"/>`,
    butterfly: (c) => `<path d="M96 96Q40 10 26 56 8 112 88 124 26 174 54 184q38 8 46-60 8 68 46 60 28-10-34-60 80-12 62-68-14-46-78 40Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M100 62v94" stroke="${c.a}" stroke-width="12" stroke-linecap="round"/><circle cx="54" cy="86" r="12" fill="${c.l}"/><circle cx="146" cy="86" r="12" fill="${c.l}"/>`,
    elephant: (c) => `<path d="M42 70Q44 32 100 32t58 38v60q-12 34-48 34H76q-34-8-34-42Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M112 112q34 4 22 42-8 26-28 12-8-10 2-24" fill="${c.g}" stroke="${c.d}" stroke-width="8"/><path d="M48 84Q14 62 22 114q6 34 28 28" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><circle cx="78" cy="88" r="7" fill="${c.a}"/><path d="m100 144 12 12m-12-12-12 12" stroke="${c.l}" stroke-width="5"/>`,
    ghost: (c) => `<path d="M48 150V82q0-52 52-52t52 52v68l-26-16-26 16-26-16Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><ellipse cx="78" cy="92" rx="9" ry="13" fill="${c.a}"/><ellipse cx="122" cy="92" rx="9" ry="13" fill="${c.a}"/><path d="M84 124q16 14 32 0" fill="none" stroke="${c.d}" stroke-width="6" stroke-linecap="round"/><path d="M64 46q36-30 72 0" fill="none" stroke="${c.l}" stroke-width="5"/>`,
    mushroom: (c) => `<path d="M24 96Q30 34 100 28q70 6 76 68-12 18-34 8l-10 10H68L58 104Q36 116 24 96Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M76 102h48l12 66H64Z" fill="${c.l}" stroke="${c.d}" stroke-width="5"/><circle cx="70" cy="68" r="10" fill="${c.a}"/><circle cx="120" cy="54" r="12" fill="${c.a}"/><circle cx="142" cy="88" r="7" fill="${c.a}"/>`,
    bruli_dragon: (c) => `<ellipse cx="100" cy="106" rx="60" ry="48" fill="${c.g}" stroke="${c.d}" stroke-width="7"/><path d="M48 82 28 58 44 112 28 146 60 136m92-54 20-24-16 54 16 34-32-10M80 146l-10 26m50-26 10 26" fill="${c.a}" stroke="${c.d}" stroke-width="5" stroke-linejoin="round"/><circle cx="162" cy="106" r="18" fill="${c.l}" stroke="${c.d}" stroke-width="5"/><path d="M68 84 100 68l32 16v42l-32 16-32-16Z" fill="none" stroke="${c.a}" stroke-width="5"/>`
  };
  SHAPES.cake = (c) => `<path d="M32 100Q34 52 100 48q66 4 68 52v62H32Z" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M32 100Q64 76 100 100t68 0" fill="none" stroke="${c.a}" stroke-width="8"/><path d="M100 48V24m-12 0h24" stroke="${c.l}" stroke-width="7" stroke-linecap="round"/><circle cx="72" cy="118" r="9" fill="${c.l}"/><circle cx="128" cy="118" r="9" fill="${c.l}"/><path d="M70 144h60" stroke="${c.d}" stroke-width="5"/>`;
  SHAPES.planet = (c) => `<ellipse cx="100" cy="108" rx="72" ry="48" fill="${c.g}" stroke="${c.d}" stroke-width="6"/><path d="M44 88 28 62 52 70m104 18 16-26-24 8M52 136l-14 26 32-8m78-18 14 26-32-8" fill="${c.a}" stroke="${c.d}" stroke-width="5"/><circle cx="166" cy="108" r="18" fill="${c.l}" stroke="${c.d}" stroke-width="5"/><path d="M70 88 100 72l30 16v38l-30 16-30-16Z" fill="none" stroke="${c.a}" stroke-width="5"/>`;

  function extras(i, c) {
    if (i === 1) return spark(34, 44, 1.5) + spark(168, 140, 1.1) + spark(160, 36, .9);
    if (i === 2) return `<ellipse class="spin" cx="100" cy="100" rx="92" ry="30" fill="none" stroke="${c.a}" stroke-width="2.5" stroke-dasharray="3 9"/>` + spark(30, 150, 1.2, c.a);
    if (i === 3) return `<ellipse cx="100" cy="14" rx="36" ry="8" fill="none" stroke="#ffe27a" stroke-width="5"/>`;
    if (i === 4) return spark(28, 40, 1.8, c.a) + spark(172, 54, 1.4, "#fff") + spark(40, 162, 1.2, c.l) + spark(166, 158, 1.9, c.a);
    return "";
  }

  // gift: {kind, serial, model, backdrop, symbol}; an un-upgraded gift (serial null) has no backdrop
  function render(gift, size = 120, bare = false) {
    const kind = Object.hasOwn(SHAPES, gift.kind) ? gift.kind : "star";
    const unique = Boolean(gift.serial);
    const index = unique ? gift.model : 0;
    const [, l, m, d, a] = MODELS[kind][index] || MODELS[kind][0];
    const n = ++uid;
    let back = "";
    if (unique && !bare) {
      const [, inner, outer] = BACKDROPS[gift.backdrop] || BACKDROPS[0];
      const path = (SYMBOLS[gift.symbol] || SYMBOLS[0])[1];
      const marks = [];
      for (const [count, radius, scale] of [[8, 68, .85], [14, 92, 1.1]]) {
        for (let k = 0; k < count; k++) {
          const t = (k / count) * Math.PI * 2 + radius;
          marks.push(`<path transform="translate(${(100 + Math.cos(t) * radius).toFixed(1)} ${(100 + Math.sin(t) * radius).toFixed(1)}) scale(${scale})" d="${path}"/>`);
        }
      }
      back = `<radialGradient id="b${n}"><stop offset="0" stop-color="${inner}"/><stop offset="1" stop-color="${outer}"/></radialGradient>
        <rect width="200" height="200" rx="22" fill="url(#b${n})"/><g fill="#fff" fill-opacity=".2" fill-rule="evenodd">${marks.join("")}</g>`;
    }
    const c = { g: `url(#g${n})`, l, m, d, a, i: index };
    const model = SHAPES[kind](c) + (unique ? extras(index, c) : "");
    const place = unique && !bare ? "translate(18 18) scale(.82)" : "";
    return `<svg class="gift-art${index === 4 ? " holo" : ""}" viewBox="0 0 200 200" width="${size}" height="${size}" aria-hidden="true">
      <defs><radialGradient id="g${n}" cx=".35" cy=".28" r=".85"><stop offset="0" stop-color="${l}"/><stop offset=".5" stop-color="${m}"/><stop offset="1" stop-color="${d}"/></radialGradient></defs>
      ${back}<g transform="${place}"><g class="float">${model}</g></g></svg>`;
  }

  const FACES = [
    ["M70 96q10-14 20 0M110 96q10-14 20 0", "M70 122q30 36 60 0Z"], ["M70 90h16M114 90h16", "M78 132q22-14 44 0"],
    ["M80 92v2M120 92v2", "M76 120q24 22 48 0"], ["M68 84l20 12-20 8M132 84l-20 12 20 8", "M76 130q12-12 24 0t24 0"],
    ["M80 92v6M120 92v6", "M90 130a10 12 0 1 0 20 0a10 12 0 1 0-20 0"], ["M68 94q12-8 22 0M110 94q12-8 22 0", "M82 124h36"],
    ["M72 90l16 12M88 90l-16 12M112 90l16 12M128 90l-16 12", "M80 132h40"], ["M70 96q10-12 20 0M116 94v4", "M74 118q26 30 52 0"],
    ["M80 88v8M120 88v8", "M84 134q16-20 32 0"], ["M66 82l26 8M134 82l-26 8M80 100v2M120 100v2", "M78 134q22-16 44 0"],
    ["M74 86a8 10 0 1 0 .1 0M126 86a8 10 0 1 0 .1 0", "M70 118q30 44 60 0"], ["M68 94h24M108 94h24", "M88 124q12 6 24 0"]];
  const COLORS = ["#ffc93c", "#6cc6ff", "#ff8ab3", "#9be564", "#c69cff", "#ff9a52"];

  function sticker(index, size = 140) {
    const [eyes, mouth] = FACES[index] || FACES[0];
    return `<svg class="sticker" viewBox="0 0 200 200" width="${size}" height="${size}" aria-label="стикер">
      <ellipse cx="100" cy="104" rx="76" ry="70" fill="${COLORS[index % 6]}" stroke="#1d2433" stroke-width="6"/>
      <ellipse cx="100" cy="104" rx="96" ry="22" fill="none" stroke="#fff" stroke-width="5" opacity=".8" transform="rotate(-18 100 104)" stroke-dasharray="130 120"/>
      <path d="${eyes}" fill="none" stroke="#1d2433" stroke-width="7" stroke-linecap="round" stroke-linejoin="round"/>
      <path d="${mouth}" fill="${mouth.endsWith("Z") ? "#7a1f35" : "none"}" stroke="#1d2433" stroke-width="7" stroke-linecap="round"/></svg>`;
  }

  return { render, sticker, MODELS, BACKDROPS, SYMBOLS, stickerCount: FACES.length };
})();

window.GiftArt = GiftArt;
