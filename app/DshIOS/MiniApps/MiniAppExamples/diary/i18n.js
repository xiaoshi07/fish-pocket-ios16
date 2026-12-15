// The phone's language: the app's own text follows it.
const language = (() => {
  const tag = (navigator.language || 'en').toLowerCase();
  if (tag.startsWith('zh')) return /hant|tw|hk|mo/.test(tag) ? 'zh-Hant' : 'zh-Hans';
  return ['ja', 'ko', 'es'].find((code) => tag.startsWith(code)) || 'en';
})();

const strings = {
  'zh-Hans': {
    today: '今天', yesterday: '昨天', writeToday: '写下今天', keepWriting: '接着写',
    howWasToday: '今天过得怎么样？',
    streak: '连续', thisMonth: '本月', words: '字数', unitDays: '天', unitEntries: '篇', unitWords: '字',
    wordCount: (n) => `${n} 字`,
    earlier: { year: '一年前的今天', month: '一个月前的今天', week: '一周前的今天' },
    search: '搜索日记', noResults: (q) => `没有找到「${q}」`, results: (n) => `${n} 篇`,
    empty: '这里会按月份排好你写下的每一天。',
    prevMonth: '上个月', nextMonth: '下个月', backToday: '回到今天',
    recap: '回顾这一周', recapWaiting: '正在读你这周的日记…', recapFailed: '这会儿没能问到，稍后再试。', recapMore: '在对话里接着聊', close: '收起', moodLabel: '心情：', addPhoto: '配一张照片', addingPhoto: '正在放进来…', removePhoto: '去掉照片',
    recapPrompt: '这是我最近 7 天的日记。像一个温柔的朋友那样，用三四句话回顾这一周：我经历了什么，心情怎么变化，最后说一句暖心的话。不用标题和列表。\n\n',
    mood: '心情', moods: ['很棒', '不错', '平静', '低落', '难过'],
    done: '完成', saved: '已保存', saving: '正在保存',
    placeholder: '写点什么……', promptLabel: '可以写写', another: '换一个',
    remove: '删除这篇日记', removeSure: '再点一次确认删除',
    prompts: [
      '今天有什么小事让你笑了？', '今天最想记住的一个画面是什么？', '今天学到了什么新东西？', '此刻你在想谁？',
      '今天有什么想对自己说的？', '今天吃到的最好吃的东西是什么？', '如果今天重来一次，你会做点什么不一样的？', '最近有什么让你期待的事？',
    ],
  },
  'zh-Hant': {
    today: '今天', yesterday: '昨天', writeToday: '寫下今天', keepWriting: '接著寫',
    howWasToday: '今天過得怎麼樣？',
    streak: '連續', thisMonth: '本月', words: '字數', unitDays: '天', unitEntries: '篇', unitWords: '字',
    wordCount: (n) => `${n} 字`,
    earlier: { year: '一年前的今天', month: '一個月前的今天', week: '一週前的今天' },
    search: '搜尋日記', noResults: (q) => `找不到「${q}」`, results: (n) => `${n} 篇`,
    empty: '這裡會按月份排好你寫下的每一天。',
    prevMonth: '上個月', nextMonth: '下個月', backToday: '回到今天',
    recap: '回顧這一週', recapWaiting: '正在讀你這週的日記…', recapFailed: '這會兒沒能問到，稍後再試。', recapMore: '在對話裡接著聊', close: '收起', moodLabel: '心情：', addPhoto: '配一張照片', addingPhoto: '正在放進來…', removePhoto: '移除照片',
    recapPrompt: '這是我最近 7 天的日記。像一個溫柔的朋友那樣，用三四句話回顧這一週：我經歷了什麼，心情怎麼變化，最後說一句暖心的話。不用標題和清單。\n\n',
    mood: '心情', moods: ['很棒', '不錯', '平靜', '低落', '難過'],
    done: '完成', saved: '已儲存', saving: '正在儲存',
    placeholder: '寫點什麼⋯⋯', promptLabel: '可以寫寫', another: '換一個',
    remove: '刪除這篇日記', removeSure: '再點一次確認刪除',
    prompts: [
      '今天有什麼小事讓你笑了？', '今天最想記住的一個畫面是什麼？', '今天學到了什麼新東西？', '此刻你在想誰？',
      '今天有什麼想對自己說的？', '今天吃到最好吃的東西是什麼？', '如果今天重來一次，你會做點什麼不一樣的？', '最近有什麼讓你期待的事？',
    ],
  },
  en: {
    today: 'Today', yesterday: 'Yesterday', writeToday: 'Write Today', keepWriting: 'Keep Writing',
    howWasToday: 'How was your day?',
    streak: 'Streak', thisMonth: 'This month', words: 'Words', unitDays: 'days', unitEntries: 'entries', unitWords: '',
    wordCount: (n) => `${n} ${n === 1 ? 'word' : 'words'}`,
    earlier: { year: 'A year ago today', month: 'A month ago today', week: 'A week ago today' },
    search: 'Search entries', noResults: (q) => `Nothing found for “${q}”`, results: (n) => `${n} ${n === 1 ? 'entry' : 'entries'}`,
    empty: 'Every day you write shows up here, sorted by month.',
    prevMonth: 'Previous month', nextMonth: 'Next month', backToday: 'Back to today',
    recap: 'Look back on this week', recapWaiting: 'Reading this week’s entries…', recapFailed: 'Couldn’t get an answer right now. Try again in a bit.', recapMore: 'Keep talking in a conversation', close: 'Hide', moodLabel: 'mood: ', addPhoto: 'Add a photo', addingPhoto: 'Adding…', removePhoto: 'Remove photo',
    recapPrompt: 'Here is my journal from the last 7 days. Like a kind friend, look back on this week in three or four sentences: what I went through, how my mood changed, and end with something warm. No headings or lists.\n\n',
    mood: 'Mood', moods: ['Great', 'Good', 'Calm', 'Low', 'Sad'],
    done: 'Done', saved: 'Saved', saving: 'Saving',
    placeholder: 'Write something…', promptLabel: 'Try this', another: 'Another',
    remove: 'Delete This Entry', removeSure: 'Tap Again to Delete',
    prompts: [
      'What small thing made you smile today?', 'What moment from today do you want to remember?', 'What did you learn today?', 'Who are you thinking of right now?',
      'What would you like to tell yourself today?', 'What was the best thing you ate today?', 'If you could redo today, what would you change?', 'What are you looking forward to?',
    ],
  },
  ja: {
    today: '今日', yesterday: '昨日', writeToday: '今日を書く', keepWriting: '続きを書く',
    howWasToday: '今日はどんな一日でしたか？',
    streak: '連続', thisMonth: '今月', words: '文字数', unitDays: '日', unitEntries: '件', unitWords: '字',
    wordCount: (n) => `${n} 文字`,
    earlier: { year: '1 年前の今日', month: '1 か月前の今日', week: '1 週間前の今日' },
    search: '日記を検索', noResults: (q) => `「${q}」は見つかりませんでした`, results: (n) => `${n} 件`,
    empty: '書いた日は、月ごとにここに並びます。',
    prevMonth: '前の月', nextMonth: '次の月', backToday: '今日に戻る',
    recap: '今週をふり返る', recapWaiting: '今週の日記を読んでいます…', recapFailed: 'いまは答えを受け取れませんでした。少ししてからもう一度どうぞ。', recapMore: '会話で続ける', close: '閉じる', moodLabel: '気分：', addPhoto: '写真を添える', addingPhoto: '追加しています…', removePhoto: '写真を外す',
    recapPrompt: 'これは最近 7 日間の私の日記です。やさしい友だちのように、3〜4 文で今週をふり返ってください。何があったか、気分がどう変わったか、最後にあたたかいひとことを。見出しや箇条書きはなしで。\n\n',
    mood: '気分', moods: ['最高', 'いい感じ', 'おだやか', 'いまいち', 'つらい'],
    done: '完了', saved: '保存しました', saving: '保存中',
    placeholder: '何か書いてみましょう…', promptLabel: 'ヒント', another: 'ほかの',
    remove: 'この日記を削除', removeSure: 'もう一度タップで削除',
    prompts: [
      '今日、思わず笑った小さなことは？', '今日いちばん覚えておきたい場面は？', '今日、新しく知ったことは？', '今、誰のことを考えていますか？',
      '今日の自分にかけたい言葉は？', '今日食べたいちばんおいしいものは？', '今日をやり直せるなら、何を変えますか？', '最近楽しみにしていることは？',
    ],
  },
  ko: {
    today: '오늘', yesterday: '어제', writeToday: '오늘 쓰기', keepWriting: '이어 쓰기',
    howWasToday: '오늘 하루는 어땠나요?',
    streak: '연속', thisMonth: '이번 달', words: '글자 수', unitDays: '일', unitEntries: '편', unitWords: '자',
    wordCount: (n) => `${n}자`,
    earlier: { year: '1년 전 오늘', month: '한 달 전 오늘', week: '일주일 전 오늘' },
    search: '일기 검색', noResults: (q) => `‘${q}’에 대한 결과가 없어요`, results: (n) => `${n}편`,
    empty: '쓴 날은 여기에 달별로 정리돼요.',
    prevMonth: '이전 달', nextMonth: '다음 달', backToday: '오늘로',
    recap: '이번 주 돌아보기', recapWaiting: '이번 주 일기를 읽는 중…', recapFailed: '지금은 답을 받지 못했어요. 잠시 후 다시 해 봐요.', recapMore: '대화에서 이어 가기', close: '접기', moodLabel: '기분: ', addPhoto: '사진 붙이기', addingPhoto: '넣는 중…', removePhoto: '사진 빼기',
    recapPrompt: '최근 7일 동안 쓴 내 일기야. 다정한 친구처럼 서너 문장으로 이번 주를 돌아봐 줘. 어떤 일이 있었는지, 기분이 어떻게 달라졌는지, 마지막엔 따뜻한 한마디로. 제목이나 목록 없이.\n\n',
    mood: '기분', moods: ['최고', '좋음', '평온', '우울', '슬픔'],
    done: '완료', saved: '저장됨', saving: '저장 중',
    placeholder: '무엇이든 적어 보세요…', promptLabel: '이런 걸 써 보세요', another: '다른 질문',
    remove: '이 일기 삭제', removeSure: '한 번 더 탭하면 삭제',
    prompts: [
      '오늘 나를 웃게 한 작은 일은?', '오늘 가장 기억하고 싶은 장면은?', '오늘 새로 배운 것은?', '지금 누가 생각나나요?',
      '오늘의 나에게 하고 싶은 말은?', '오늘 먹은 것 중 가장 맛있었던 건?', '오늘을 다시 산다면 무엇을 바꾸고 싶나요?', '요즘 기대되는 일은?',
    ],
  },
  es: {
    today: 'Hoy', yesterday: 'Ayer', writeToday: 'Escribir hoy', keepWriting: 'Seguir escribiendo',
    howWasToday: '¿Qué tal tu día?',
    streak: 'Racha', thisMonth: 'Este mes', words: 'Palabras', unitDays: 'días', unitEntries: 'entradas', unitWords: '',
    wordCount: (n) => `${n} ${n === 1 ? 'palabra' : 'palabras'}`,
    earlier: { year: 'Hace un año', month: 'Hace un mes', week: 'Hace una semana' },
    search: 'Buscar en el diario', noResults: (q) => `No hay nada con «${q}»`, results: (n) => `${n} ${n === 1 ? 'entrada' : 'entradas'}`,
    empty: 'Cada día que escribas aparecerá aquí, ordenado por meses.',
    prevMonth: 'Mes anterior', nextMonth: 'Mes siguiente', backToday: 'Volver a hoy',
    recap: 'Repasar esta semana', recapWaiting: 'Leyendo tus entradas de la semana…', recapFailed: 'No se pudo obtener respuesta ahora. Prueba de nuevo en un rato.', recapMore: 'Seguir en una conversación', close: 'Ocultar', moodLabel: 'ánimo: ', addPhoto: 'Añadir una foto', addingPhoto: 'Añadiendo…', removePhoto: 'Quitar foto',
    recapPrompt: 'Este es mi diario de los últimos 7 días. Como un amigo cariñoso, repasa esta semana en tres o cuatro frases: qué viví, cómo cambió mi ánimo, y termina con algo cálido. Sin títulos ni listas.\n\n',
    mood: 'Ánimo', moods: ['Genial', 'Bien', 'Tranquilo', 'Bajo', 'Triste'],
    done: 'Listo', saved: 'Guardado', saving: 'Guardando',
    placeholder: 'Escribe algo…', promptLabel: 'Una idea', another: 'Otra',
    remove: 'Eliminar esta entrada', removeSure: 'Toca otra vez para eliminar',
    prompts: [
      '¿Qué pequeña cosa te hizo sonreír hoy?', '¿Qué momento de hoy quieres recordar?', '¿Qué aprendiste hoy?', '¿En quién estás pensando ahora?',
      '¿Qué te dirías a ti mismo hoy?', '¿Qué fue lo más rico que comiste hoy?', 'Si pudieras repetir hoy, ¿qué harías distinto?', '¿Qué estás esperando con ilusión?',
    ],
  },
};

export const t = strings[language];
export const locale = language;
/// Weeks start on Sunday in English and on Monday elsewhere.
export const weekStart = language === 'en' ? 0 : 1;
