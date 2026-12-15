// The phone's language: the app's own text follows it.
const language = (() => {
  const tag = (navigator.language || 'en').toLowerCase();
  if (tag.startsWith('zh')) return /hant|tw|hk|mo/.test(tag) ? 'zh-Hant' : 'zh-Hans';
  return ['ja', 'ko', 'es'].find((code) => tag.startsWith(code)) || 'en';
})();

// The JSON the agent is asked for. The keys stay English in every language: the page reads them.
const shape = (today, currency) =>
  `{"merchant": "", "total": 0, "currency": "${currency}", "date": "${today}", "category": "other", "items": [{"name": "", "amount": 0}], "note": ""}`;

const strings = {
  'zh-Hans': {
    spent: '支出', count: (n) => `${n} 笔`, also: (money) => `另有 ${money}`, byCategory: '花在哪儿',
    prevMonth: '上个月', nextMonth: '下个月', backToThisMonth: '回到本月',
    empty: '这个月还没有记账。拍张小票，或者手动记一笔。',
    today: '今天', yesterday: '昨天',
    scan: '拍小票', album: '从相册选', manual: '记一笔',
    currencyTitle: '默认币种', currencyNote: '新记的账默认用这个币种，合计和分类只算这个币种的账。',
    newEntry: '记一笔', editEntry: '编辑', checkReceipt: '核对小票',
    cancel: '取消', add: '记一笔', save: '保存',
    amount: '金额', category: '类别', merchant: '商家', merchantPlaceholder: '在哪儿花的', date: '日期',
    note: '备注', notePlaceholder: '可以不填', items: '明细',
    remove: '删除这笔', removeSure: '再点一次删除', amountMissing: '先填一下金额', fromReceipt: '小票',
    reading: 'Agent 正在看小票…', replying: 'Agent 在回复了…', waited: (s) => `已等 ${s} 秒`,
    readingNote: '识别交给 Agent，一般要十几秒到一分钟。', stopWaiting: '不等了',
    outside: '拍小票要在 Fish Pocket 里打开这个 Mini App 才能用。手动记一笔不受影响。',
    tooOld: '更新 Fish Pocket 后才能拍小票。手动记一笔不受影响。',
    notHere: '这里用不了拍小票。手动记一笔不受影响。',
    engine: 'Agent 没能启动，过一会儿再试试。',
    failed: '这次没识别成功，可以再试一次，或者手动填。',
    unreadable: '没能从 Agent 的回复里读出金额，对照照片手动填一下吧。',
    notReceipt: '这张照片看起来不是小票。',
    badPhoto: '这张照片读不了，换一张试试。',
    retry: '再试一次', fillIn: '手动填写', seeReply: '看看 Agent 怎么说', close: '关闭',
    saved: (money) => `记好了 · ${money}`,
    categories: { food: '餐饮', groceries: '超市日用', transport: '交通', shopping: '购物', home: '居家', fun: '娱乐', health: '医疗', other: '其他' },
    prompt: ({ today, currency, ids, names }) => [
      '请读照片里的小票，帮我记一笔账。只回复一个 JSON 对象，不要写别的文字，也不要改动任何文件：这个 Mini App 会自己保存。',
      '',
      shape(today, currency),
      '',
      '- merchant：商家名。',
      '- total：实际付了多少钱，写数字；有折扣、找零时以实付为准。',
      `- currency：三个字母的币种代码，小票上看不出就用 ${currency}。`,
      `- date：小票上的日期，格式 YYYY-MM-DD；没有日期就用今天 ${today}，没有年份就用今年。`,
      `- category：从这几个里选一个：${ids.map((id) => `${id}（${names[id]}）`).join('、')}。`,
      '- items：买了什么，每项的名字和金额；看不清可以省略。',
      '- note：一句简短的备注，可以空着。',
      '照片不是小票，或者读不出金额时，只回复 {"error": "原因"}。',
    ].join('\n'),
  },
  'zh-Hant': {
    spent: '支出', count: (n) => `${n} 筆`, also: (money) => `另有 ${money}`, byCategory: '花在哪裡',
    prevMonth: '上個月', nextMonth: '下個月', backToThisMonth: '回到本月',
    empty: '這個月還沒有記帳。拍張收據，或者手動記一筆。',
    today: '今天', yesterday: '昨天',
    scan: '拍收據', album: '從相簿選', manual: '記一筆',
    currencyTitle: '預設幣別', currencyNote: '新記的帳預設用這個幣別，合計和分類只算這個幣別的帳。',
    newEntry: '記一筆', editEntry: '編輯', checkReceipt: '核對收據',
    cancel: '取消', add: '記一筆', save: '儲存',
    amount: '金額', category: '類別', merchant: '商家', merchantPlaceholder: '在哪裡花的', date: '日期',
    note: '備註', notePlaceholder: '可以不填', items: '明細',
    remove: '刪除這筆', removeSure: '再點一次刪除', amountMissing: '先填一下金額', fromReceipt: '收據',
    reading: 'Agent 正在看收據⋯', replying: 'Agent 正在回覆⋯', waited: (s) => `已等 ${s} 秒`,
    readingNote: '辨識交給 Agent，通常要十幾秒到一分鐘。', stopWaiting: '不等了',
    outside: '拍收據要在 Fish Pocket 裡開啟這個 Mini App 才能使用。手動記一筆不受影響。',
    tooOld: '更新 Fish Pocket 後才能拍收據。手動記一筆不受影響。',
    notHere: '這裡無法使用拍收據。手動記一筆不受影響。',
    engine: 'Agent 沒能啟動，過一會兒再試試。',
    failed: '這次沒辨識成功，可以再試一次，或者手動填寫。',
    unreadable: '沒能從 Agent 的回覆裡讀出金額，對照照片手動填一下吧。',
    notReceipt: '這張照片看起來不是收據。',
    badPhoto: '這張照片讀不出來，換一張試試。',
    retry: '再試一次', fillIn: '手動填寫', seeReply: '看看 Agent 怎麼說', close: '關閉',
    saved: (money) => `記好了 · ${money}`,
    categories: { food: '餐飲', groceries: '超市日用', transport: '交通', shopping: '購物', home: '居家', fun: '娛樂', health: '醫療', other: '其他' },
    prompt: ({ today, currency, ids, names }) => [
      '請讀照片裡的收據，幫我記一筆帳。只回覆一個 JSON 物件，不要寫別的文字，也不要改動任何檔案：這個 Mini App 會自己儲存。',
      '',
      shape(today, currency),
      '',
      '- merchant：商家名稱。',
      '- total：實際付了多少錢，寫數字；有折扣、找零時以實付為準。',
      `- currency：三個字母的幣別代碼，收據上看不出來就用 ${currency}。`,
      `- date：收據上的日期，格式 YYYY-MM-DD；沒有日期就用今天 ${today}，沒有年份就用今年。`,
      `- category：從這幾個裡選一個：${ids.map((id) => `${id}（${names[id]}）`).join('、')}。`,
      '- items：買了什麼，每項的名稱和金額；看不清楚可以省略。',
      '- note：一句簡短的備註，可以空著。',
      '照片不是收據，或者讀不出金額時，只回覆 {"error": "原因"}。',
    ].join('\n'),
  },
  en: {
    spent: 'Spent', count: (n) => `${n} ${n === 1 ? 'expense' : 'expenses'}`, also: (money) => `plus ${money}`, byCategory: 'Where it went',
    prevMonth: 'Previous month', nextMonth: 'Next month', backToThisMonth: 'This Month',
    empty: 'Nothing logged this month yet. Snap a receipt, or add an expense by hand.',
    today: 'Today', yesterday: 'Yesterday',
    scan: 'Snap Receipt', album: 'Choose from Photos', manual: 'Add',
    currencyTitle: 'Default Currency', currencyNote: 'New expenses use this currency. Totals and categories count only the expenses in it.',
    newEntry: 'New Expense', editEntry: 'Edit Expense', checkReceipt: 'Check Receipt',
    cancel: 'Cancel', add: 'Add', save: 'Save',
    amount: 'Amount', category: 'Category', merchant: 'Merchant', merchantPlaceholder: 'Where you spent it', date: 'Date',
    note: 'Note', notePlaceholder: 'Optional', items: 'Items',
    remove: 'Delete Expense', removeSure: 'Tap Again to Delete', amountMissing: 'Enter an amount first', fromReceipt: 'Receipt',
    reading: 'The agent is reading the receipt…', replying: 'The agent is answering…', waited: (s) => `${s} s so far`,
    readingNote: 'The agent reads it for you. It usually takes 10 seconds to a minute.', stopWaiting: 'Stop Waiting',
    outside: 'Snapping receipts works when this Mini App is opened in Fish Pocket. You can still add expenses by hand.',
    tooOld: 'Update Fish Pocket to snap receipts. You can still add expenses by hand.',
    notHere: 'Snapping receipts isn’t available here. You can still add expenses by hand.',
    engine: 'The agent couldn’t start. Try again in a moment.',
    failed: 'That didn’t work this time. Try again, or fill it in yourself.',
    unreadable: 'Couldn’t find an amount in the agent’s answer. Fill it in from the photo.',
    notReceipt: 'This photo doesn’t look like a receipt.',
    badPhoto: 'This photo can’t be read. Try another one.',
    retry: 'Try Again', fillIn: 'Fill In Myself', seeReply: 'See the Agent’s Answer', close: 'Close',
    saved: (money) => `Added · ${money}`,
    categories: { food: 'Food & Drink', groceries: 'Groceries', transport: 'Transport', shopping: 'Shopping', home: 'Home', fun: 'Fun', health: 'Health', other: 'Other' },
    prompt: ({ today, currency, ids, names }) => [
      'Please read the receipt in the photo and log it as an expense for me. Reply with one JSON object only, no other text, and don’t change any files: this Mini App saves it itself.',
      '',
      shape(today, currency),
      '',
      '- merchant: the shop’s name.',
      '- total: what was actually paid, as a number; after discounts, not counting change.',
      `- currency: the three-letter currency code; ${currency} if the receipt doesn’t show one.`,
      `- date: the date on the receipt, as YYYY-MM-DD; today, ${today}, if there is none, and this year if it has no year.`,
      `- category: one of ${ids.map((id) => `${id} (${names[id]})`).join(', ')}.`,
      '- items: what was bought, each with its name and amount; leave it out if you can’t read them.',
      '- note: a short note, or empty.',
      'If the photo isn’t a receipt or you can’t read the amount, reply only {"error": "why"}.',
    ].join('\n'),
  },
  ja: {
    spent: '支出', count: (n) => `${n} 件`, also: (money) => `ほかに ${money}`, byCategory: '使いみち',
    prevMonth: '前の月', nextMonth: '次の月', backToThisMonth: '今月に戻る',
    empty: '今月はまだ記録がありません。レシートを撮るか、手で入力しましょう。',
    today: '今日', yesterday: '昨日',
    scan: 'レシートを撮る', album: '写真から選ぶ', manual: '入力',
    currencyTitle: '標準の通貨', currencyNote: '新しく記録する支出はこの通貨になります。合計とカテゴリは、この通貨の支出だけで計算します。',
    newEntry: '支出を記録', editEntry: '支出を編集', checkReceipt: 'レシートを確認',
    cancel: 'キャンセル', add: '記録', save: '保存',
    amount: '金額', category: 'カテゴリ', merchant: 'お店', merchantPlaceholder: 'どこで使った？', date: '日付',
    note: 'メモ', notePlaceholder: '空欄でもOK', items: '明細',
    remove: 'この支出を削除', removeSure: 'もう一度タップで削除', amountMissing: '先に金額を入力してください', fromReceipt: 'レシート',
    reading: 'エージェントがレシートを読んでいます…', replying: 'エージェントが返答しています…', waited: (s) => `${s} 秒経過`,
    readingNote: '読み取りはエージェントが行います。ふつうは十数秒から1分ほどです。', stopWaiting: '待つのをやめる',
    outside: 'レシートの読み取りは、このミニアプリを Fish Pocket で開いたときに使えます。手入力はそのまま使えます。',
    tooOld: 'レシートを読み取るには Fish Pocket をアップデートしてください。手入力はそのまま使えます。',
    notHere: 'ここではレシートの読み取りは使えません。手入力はそのまま使えます。',
    engine: 'エージェントを起動できませんでした。少し待ってからもう一度お試しください。',
    failed: '今回は読み取れませんでした。もう一度試すか、手で入力してください。',
    unreadable: 'エージェントの返答から金額を読み取れませんでした。写真を見ながら入力してください。',
    notReceipt: 'この写真はレシートではないようです。',
    badPhoto: 'この写真は読み込めません。別の写真でお試しください。',
    retry: 'もう一度', fillIn: '手で入力', seeReply: 'エージェントの返答を見る', close: '閉じる',
    saved: (money) => `記録しました · ${money}`,
    categories: { food: '食費', groceries: '日用品', transport: '交通費', shopping: '買い物', home: '住まい', fun: '娯楽', health: '医療', other: 'その他' },
    prompt: ({ today, currency, ids, names }) => [
      '写真のレシートを読んで、支出として記録してください。JSON オブジェクトを1つだけ返し、ほかの文章は書かず、ファイルも変更しないでください。保存はこのミニアプリが行います。',
      '',
      shape(today, currency),
      '',
      '- merchant：お店の名前。',
      '- total：実際に支払った金額を数値で。割引後の金額で、おつりは含めません。',
      `- currency：3文字の通貨コード。レシートからわからなければ ${currency}。`,
      `- date：レシートの日付を YYYY-MM-DD で。日付がなければ今日（${today}）、年がなければ今年。`,
      `- category：次のどれか1つ：${ids.map((id) => `${id}（${names[id]}）`).join('、')}。`,
      '- items：買ったもの。それぞれの名前と金額。読めなければ省略してかまいません。',
      '- note：短いメモ。空でもかまいません。',
      '写真がレシートでない場合や金額が読めない場合は、{"error": "理由"} だけを返してください。',
    ].join('\n'),
  },
  ko: {
    spent: '지출', count: (n) => `${n}건`, also: (money) => `그 밖에 ${money}`, byCategory: '어디에 썼나',
    prevMonth: '이전 달', nextMonth: '다음 달', backToThisMonth: '이번 달로',
    empty: '이번 달은 아직 기록이 없어요. 영수증을 찍거나 직접 입력해 보세요.',
    today: '오늘', yesterday: '어제',
    scan: '영수증 찍기', album: '사진에서 고르기', manual: '직접 입력',
    currencyTitle: '기본 통화', currencyNote: '새로 기록하는 지출은 이 통화로 적어요. 합계와 분류는 이 통화의 지출만 계산해요.',
    newEntry: '지출 기록', editEntry: '지출 편집', checkReceipt: '영수증 확인',
    cancel: '취소', add: '기록', save: '저장',
    amount: '금액', category: '분류', merchant: '가게', merchantPlaceholder: '어디에서 썼나요', date: '날짜',
    note: '메모', notePlaceholder: '비워 둬도 돼요', items: '내역',
    remove: '이 지출 삭제', removeSure: '한 번 더 탭하면 삭제', amountMissing: '금액을 먼저 입력해 주세요', fromReceipt: '영수증',
    reading: '에이전트가 영수증을 읽고 있어요…', replying: '에이전트가 답하고 있어요…', waited: (s) => `${s}초째 기다리는 중`,
    readingNote: '에이전트가 대신 읽어 줘요. 보통 10초에서 1분쯤 걸려요.', stopWaiting: '그만 기다리기',
    outside: '영수증 찍기는 이 미니 앱을 Fish Pocket에서 열었을 때만 쓸 수 있어요. 직접 입력은 그대로 쓸 수 있어요.',
    tooOld: 'Fish Pocket을 업데이트하면 영수증을 찍을 수 있어요. 직접 입력은 그대로 쓸 수 있어요.',
    notHere: '여기서는 영수증 찍기를 쓸 수 없어요. 직접 입력은 그대로 쓸 수 있어요.',
    engine: '에이전트를 시작하지 못했어요. 잠시 후 다시 해 보세요.',
    failed: '이번에는 읽지 못했어요. 다시 해 보거나 직접 입력해 주세요.',
    unreadable: '에이전트의 답에서 금액을 찾지 못했어요. 사진을 보면서 직접 입력해 주세요.',
    notReceipt: '영수증 사진이 아닌 것 같아요.',
    badPhoto: '이 사진은 읽을 수 없어요. 다른 사진으로 해 보세요.',
    retry: '다시 해 보기', fillIn: '직접 입력', seeReply: '에이전트의 답 보기', close: '닫기',
    saved: (money) => `기록했어요 · ${money}`,
    categories: { food: '식비', groceries: '장보기', transport: '교통', shopping: '쇼핑', home: '주거', fun: '여가', health: '의료', other: '기타' },
    prompt: ({ today, currency, ids, names }) => [
      '사진 속 영수증을 읽고 지출로 기록해 주세요. JSON 객체 하나만 답하고, 다른 글은 쓰지 말고, 파일도 바꾸지 마세요. 저장은 이 미니 앱이 직접 해요.',
      '',
      shape(today, currency),
      '',
      '- merchant: 가게 이름.',
      '- total: 실제로 낸 금액을 숫자로. 할인 후 금액이고 거스름돈은 빼요.',
      `- currency: 세 글자 통화 코드. 영수증에서 알 수 없으면 ${currency}.`,
      `- date: 영수증의 날짜를 YYYY-MM-DD로. 날짜가 없으면 오늘(${today}), 연도가 없으면 올해.`,
      `- category: 다음 중 하나: ${ids.map((id) => `${id}(${names[id]})`).join(', ')}.`,
      '- items: 산 것들의 이름과 금액. 읽기 어려우면 빼도 돼요.',
      '- note: 짧은 메모. 비워 둬도 돼요.',
      '영수증이 아니거나 금액을 읽을 수 없으면 {"error": "이유"}만 답해 주세요.',
    ].join('\n'),
  },
  es: {
    spent: 'Gastado', count: (n) => `${n} ${n === 1 ? 'gasto' : 'gastos'}`, also: (money) => `y además ${money}`, byCategory: 'En qué se fue',
    prevMonth: 'Mes anterior', nextMonth: 'Mes siguiente', backToThisMonth: 'Este mes',
    empty: 'Aún no hay gastos este mes. Haz una foto a un recibo o añade uno a mano.',
    today: 'Hoy', yesterday: 'Ayer',
    scan: 'Foto al recibo', album: 'Elegir de Fotos', manual: 'Añadir',
    currencyTitle: 'Moneda predeterminada', currencyNote: 'Los gastos nuevos usan esta moneda. Los totales y las categorías solo cuentan los gastos en ella.',
    newEntry: 'Nuevo gasto', editEntry: 'Editar gasto', checkReceipt: 'Revisar recibo',
    cancel: 'Cancelar', add: 'Añadir', save: 'Guardar',
    amount: 'Importe', category: 'Categoría', merchant: 'Comercio', merchantPlaceholder: 'Dónde lo gastaste', date: 'Fecha',
    note: 'Nota', notePlaceholder: 'Opcional', items: 'Detalle',
    remove: 'Eliminar gasto', removeSure: 'Toca otra vez para eliminar', amountMissing: 'Primero escribe el importe', fromReceipt: 'Recibo',
    reading: 'El agente está leyendo el recibo…', replying: 'El agente está respondiendo…', waited: (s) => `${s} s esperando`,
    readingNote: 'Lo lee el agente por ti. Suele tardar entre 10 segundos y un minuto.', stopWaiting: 'Dejar de esperar',
    outside: 'Las fotos de recibos funcionan cuando esta miniapp se abre en Fish Pocket. Puedes seguir añadiendo gastos a mano.',
    tooOld: 'Actualiza Fish Pocket para leer recibos. Puedes seguir añadiendo gastos a mano.',
    notHere: 'Aquí no se pueden leer recibos. Puedes seguir añadiendo gastos a mano.',
    engine: 'El agente no pudo arrancar. Inténtalo de nuevo en un momento.',
    failed: 'Esta vez no ha salido. Inténtalo otra vez o rellénalo tú.',
    unreadable: 'No hemos encontrado el importe en la respuesta del agente. Rellénalo mirando la foto.',
    notReceipt: 'Esta foto no parece un recibo.',
    badPhoto: 'No se puede leer esta foto. Prueba con otra.',
    retry: 'Reintentar', fillIn: 'Rellenar a mano', seeReply: 'Ver la respuesta del agente', close: 'Cerrar',
    saved: (money) => `Añadido · ${money}`,
    categories: { food: 'Comida', groceries: 'Súper', transport: 'Transporte', shopping: 'Compras', home: 'Hogar', fun: 'Ocio', health: 'Salud', other: 'Otros' },
    prompt: ({ today, currency, ids, names }) => [
      'Lee el recibo de la foto y anótalo como un gasto. Responde solo con un objeto JSON, sin más texto, y no cambies ningún archivo: esta miniapp lo guarda por su cuenta.',
      '',
      shape(today, currency),
      '',
      '- merchant: el nombre del comercio.',
      '- total: lo que se pagó de verdad, como número; con los descuentos aplicados y sin contar el cambio.',
      `- currency: el código de moneda de tres letras; ${currency} si el recibo no la muestra.`,
      `- date: la fecha del recibo, como YYYY-MM-DD; hoy (${today}) si no tiene, y este año si no lleva año.`,
      `- category: una de ${ids.map((id) => `${id} (${names[id]})`).join(', ')}.`,
      '- items: lo que se compró, cada cosa con su nombre e importe; omítelo si no se lee.',
      '- note: una nota breve, o vacía.',
      'Si la foto no es un recibo o no se lee el importe, responde solo {"error": "motivo"}.',
    ].join('\n'),
  },
};

export const t = strings[language];
export const locale = language;

// The currency a new user most likely pays in, from the phone's region.
const REGIONS = {
  CN: 'CNY', TW: 'TWD', HK: 'HKD', MO: 'MOP', JP: 'JPY', KR: 'KRW', US: 'USD', GB: 'GBP', AU: 'AUD', NZ: 'NZD',
  CA: 'CAD', SG: 'SGD', MY: 'MYR', TH: 'THB', PH: 'PHP', ID: 'IDR', VN: 'VND', IN: 'INR', MX: 'MXN', AR: 'ARS',
  CO: 'COP', CL: 'CLP', PE: 'PEN', BR: 'BRL', CH: 'CHF', SE: 'SEK', NO: 'NOK', DK: 'DKK', PL: 'PLN', CZ: 'CZK',
  HU: 'HUF', TR: 'TRY', AE: 'AED', SA: 'SAR', IL: 'ILS', ZA: 'ZAR',
};
const EURO = ['AT', 'BE', 'CY', 'DE', 'EE', 'ES', 'FI', 'FR', 'GR', 'HR', 'IE', 'IT', 'LT', 'LU', 'LV', 'MT', 'NL', 'PT', 'SI', 'SK'];
const BY_LANGUAGE = { 'zh-Hans': 'CNY', 'zh-Hant': 'TWD', ja: 'JPY', ko: 'KRW', es: 'EUR', en: 'USD' };

export const defaultCurrency = (() => {
  try {
    const region = new Intl.Locale(navigator.language || 'en').maximize().region;
    if (REGIONS[region]) return REGIONS[region];
    if (EURO.includes(region)) return 'EUR';
  } catch {}
  return BY_LANGUAGE[language];
})();

/// Currencies offered in the picker, besides any already used.
export const CURRENCIES = ['CNY', 'HKD', 'TWD', 'JPY', 'KRW', 'USD', 'EUR', 'GBP', 'SGD', 'AUD', 'CAD', 'THB', 'MYR', 'MXN', 'CHF'];

const currencyNames = (() => {
  try {
    return new Intl.DisplayNames(locale, { type: 'currency' });
  } catch {
    return null;
  }
})();
export const currencyName = (code) => {
  try {
    return currencyNames?.of(code) || code;
  } catch {
    return code;
  }
};

const formatters = new Map();
/// An amount in its currency, written the way the user's language writes money.
export function money(amount, currency) {
  if (!formatters.has(currency)) {
    let format;
    try {
      format = new Intl.NumberFormat(locale, { style: 'currency', currency }).format;
    } catch {
      const plain = new Intl.NumberFormat(locale, { maximumFractionDigits: 2 }).format;
      format = (value) => `${plain(value)} ${currency}`;
    }
    formatters.set(currency, format);
  }
  return formatters.get(currency)(amount);
}
