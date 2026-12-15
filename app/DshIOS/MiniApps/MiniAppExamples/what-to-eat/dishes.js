// The dishes the page shakes out by itself, when the agent cannot be asked (outside Fish Pocket,
// in the agent's browser, or when its answer did not come). Tags are the preference chips' ids.

const dish = (emoji, tags, zhHans, zhHant, en, ja, ko, es) => ({
  emoji,
  tags,
  name: { 'zh-Hans': zhHans, 'zh-Hant': zhHant, en, ja, ko, es },
});

export const DISHES = [
  dish('🌶️', ['spicy', 'cheap', 'quick'], '麻辣烫', '麻辣燙', 'Malatang', 'マーラータン', '마라탕', 'Malatang'),
  dish('🍜', ['noodles', 'cheap', 'quick'], '牛肉拉面', '牛肉拉麵', 'Beef Noodle Soup', '牛肉麺', '우육면', 'Sopa de fideos con ternera'),
  dish('🍗', ['rice', 'cheap', 'quick'], '黄焖鸡米饭', '黃燜雞米飯', 'Braised Chicken Rice', '鶏肉の煮込みご飯', '황먼지 덮밥', 'Arroz con pollo estofado'),
  dish('🐟', ['spicy', 'rice'], '酸菜鱼', '酸菜魚', 'Fish with Pickled Greens', '白身魚の酸菜煮込み', '쏸차이위', 'Pescado con verdura encurtida'),
  dish('🌶️', ['spicy', 'rice', 'cheap'], '麻婆豆腐', '麻婆豆腐', 'Mapo Tofu', '麻婆豆腐', '마파두부', 'Tofu mapo'),
  dish('🥜', ['spicy', 'rice'], '宫保鸡丁', '宮保雞丁', 'Kung Pao Chicken', 'クンパオチキン', '꿍바오지딩', 'Pollo Kung Pao'),
  dish('🍅', ['rice', 'cheap', 'quick', 'light'], '番茄炒蛋盖饭', '番茄炒蛋蓋飯', 'Tomato and Egg over Rice', 'トマトと卵の炒め丼', '토마토 달걀볶음 덮밥', 'Arroz con huevo y tomate'),
  dish('🍲', ['rice'], '煲仔饭', '煲仔飯', 'Claypot Rice', '香港風土鍋ご飯', '홍콩식 뚝배기밥', 'Arroz en olla de barro'),
  dish('🥣', ['light', 'cheap', 'quick'], '皮蛋瘦肉粥', '皮蛋瘦肉粥', 'Pork and Century Egg Congee', 'ピータンと豚肉のお粥', '피단 돼지고기 죽', 'Congee de cerdo y huevo centenario'),
  dish('🥟', ['light', 'cheap', 'quick'], '鲜肉馄饨', '鮮肉餛飩', 'Pork Wontons', 'ワンタン', '완탕', 'Wontons de cerdo'),
  dish('🥟', ['cheap'], '饺子', '水餃', 'Dumplings', '水餃子', '물만두', 'Empanadillas chinas'),
  dish('🌶️', ['noodles', 'spicy', 'cheap', 'quick'], '重庆小面', '重慶小麵', 'Chongqing Spicy Noodles', '重慶風ピリ辛麺', '충칭 샤오몐', 'Fideos picantes de Chongqing'),
  dish('🍜', ['noodles', 'cheap', 'quick'], '热干面', '熱乾麵', 'Wuhan Hot Dry Noodles', '武漢風汁なし麺', '우한식 비빔국수', 'Fideos secos de Wuhan'),
  dish('🍜', ['noodles', 'spicy', 'cheap'], '螺蛳粉', '螺螄粉', 'Luosifen', 'ルオスーフェン', '뤄쓰펀', 'Luosifen'),
  dish('🍲', ['spicy'], '火锅', '火鍋', 'Hot Pot', '火鍋', '훠궈', 'Olla caliente'),
  dish('🍣', ['light', 'rice'], '寿司', '壽司', 'Sushi', '寿司', '초밥', 'Sushi'),
  dish('🍜', ['noodles', 'quick'], '日式拉面', '日式拉麵', 'Ramen', 'ラーメン', '라멘', 'Ramen'),
  dish('🍛', ['rice', 'quick'], '咖喱饭', '咖哩飯', 'Curry Rice', 'カレーライス', '카레라이스', 'Arroz con curry'),
  dish('🍜', ['noodles', 'light'], '过桥米线', '過橋米線', 'Yunnan Rice Noodle Soup', '雲南の米麺スープ', '윈난식 쌀국수', 'Sopa de fideos de arroz de Yunnan'),
  dish('🥗', ['light', 'quick'], '轻食沙拉', '輕食沙拉', 'Salad Bowl', 'サラダボウル', '샐러드 볼', 'Bol de ensalada'),
  dish('🍔', ['quick', 'cheap'], '汉堡', '漢堡', 'Burger', 'ハンバーガー', '햄버거', 'Hamburguesa'),
  dish('🍕', [], '披萨', '披薩', 'Pizza', 'ピザ', '피자', 'Pizza'),
  dish('🥩', [], '烤肉', '烤肉', 'Barbecue', '焼肉', '고기구이', 'Carne a la parrilla'),
  dish('🍜', ['noodles', 'light'], '越南河粉', '越南河粉', 'Pho', 'フォー', '베트남 쌀국수', 'Pho'),
  dish('🍚', ['rice', 'spicy'], '石锅拌饭', '石鍋拌飯', 'Bibimbap', '石焼ビビンバ', '돌솥비빔밥', 'Bibimbap'),
  dish('🍲', ['spicy', 'noodles'], '部队锅', '部隊鍋', 'Army Stew', 'プデチゲ', '부대찌개', 'Guiso coreano budae jjigae'),
  dish('🫓', ['cheap', 'quick'], '煎饼果子', '煎餅果子', 'Jianbing Crepe', '中華クレープ', '젠빙', 'Crepe chino jianbing'),
  dish('🥢', ['light', 'cheap'], '肠粉', '腸粉', 'Rice Noodle Rolls', 'チョンファン', '창펀', 'Rollos de fideo de arroz'),
  dish('🍚', ['rice', 'cheap', 'quick'], '卤肉饭', '滷肉飯', 'Braised Pork Rice', 'ルーローハン', '루러우판', 'Arroz con cerdo estofado'),
  dish('🍝', ['noodles', 'quick'], '意大利面', '義大利麵', 'Pasta', 'パスタ', '파스타', 'Pasta'),
  dish('🍗', ['quick'], '炸鸡', '炸雞', 'Fried Chicken', 'フライドチキン', '치킨', 'Pollo frito'),
  dish('🍱', ['rice', 'cheap', 'quick'], '便当', '便當', 'Bento', 'お弁当', '도시락', 'Bento'),
  dish('🌮', ['cheap', 'quick'], '塔可', '塔可', 'Tacos', 'タコス', '타코', 'Tacos'),
  dish('🍲', ['light'], '清汤牛腩', '清湯牛腩', 'Clear Beef Brisket Soup', '牛バラ肉の澄ましスープ', '맑은 소고기 양지탕', 'Caldo claro de falda de res'),
];

const FLAVOURS = ['spicy', 'light', 'cheap', 'quick'];
const STAPLES = ['rice', 'noodles'];

/// The dishes that fit the chosen chips: every flavour chosen, and any one of the staples chosen.
/// When none fits all of them, the ones that fit most; with none chosen, every dish.
export function fitting(prefs) {
  const flavours = prefs.filter((pref) => FLAVOURS.includes(pref));
  const staples = prefs.filter((pref) => STAPLES.includes(pref));
  const score = (item) =>
    flavours.filter((pref) => item.tags.includes(pref)).length + (staples.length && staples.some((pref) => item.tags.includes(pref)) ? 1 : 0);
  const best = flavours.length + (staples.length ? 1 : 0);
  if (!best) return DISHES;
  for (let want = best; want > 0; want--) {
    const found = DISHES.filter((item) => score(item) >= want);
    if (found.length) return found;
  }
  return DISHES;
}

// A picture for a place or dish the agent named, from words in its name or what it serves.
const GUESSES = [
  ['🍣', /寿司|壽司|すし|鮨|sushi|스시|초밥/i],
  ['🍲', /火锅|火鍋|hot ?pot|鍋|锅|찌개|전골|stew|olla|guiso/i],
  ['🍕', /披萨|披薩|pizza|ピザ|피자/i],
  ['🍔', /汉堡|漢堡|burger|バーガー|버거|hamburguesa/i],
  ['🍛', /咖喱|咖哩|カレー|curry|카레/i],
  ['🍝', /意面|意大利面|義大利麵|pasta|spaghetti|パスタ|파스타/i],
  ['🍜', /面|麵|麺|粉|ラーメン|うどん|そば|noodle|ramen|pho|フォー|udon|국수|라면|라멘|쌀국수|fideo/i],
  ['🥟', /饺|餃|馄饨|餛飩|包子|汤包|湯包|生煎|点心|點心|dim ?sum|dumpling|gyoza|wonton|ワンタン|만두|완탕|empanadilla/i],
  ['🥣', /粥|congee|porridge|お粥|おかゆ|죽/i],
  ['🐟', /鱼|魚|海鲜|海鮮|fish|seafood|생선|pescado|marisco/i],
  ['🍗', /鸡|雞|鶏|chicken|チキン|치킨|닭|pollo/i],
  ['🥩', /烤肉|牛排|焼肉|烧烤|燒烤|steak|bbq|barbecue|grill|고기|갈비|parrilla|asado/i],
  ['🥗', /沙拉|轻食|輕食|salad|サラダ|샐러드|ensalada/i],
  ['🌮', /taco|墨西哥|メキシコ|멕시코|mexican|mexicana/i],
  ['🍱', /便当|便當|弁当|bento|도시락/i],
  ['☕', /咖啡|cafe|café|coffee|カフェ|카페/i],
  ['🍚', /饭|飯|ご飯|丼|rice|밥|arroz/i],
  ['🌶️', /川菜|湘菜|辣|spicy|sichuan|hunan|辛|매운|picante/i],
];
const PLAIN = ['🍽️', '🥢', '🥘'];

export function guessEmoji(text, index = 0) {
  const found = GUESSES.find(([, pattern]) => pattern.test(text || ''));
  return found ? found[0] : PLAIN[index % PLAIN.length];
}
