import 'app_strings.dart';

/// Display translations for interest category names and tags.
///
/// The profile stores the FRENCH label as the stable key (so existing data and
/// interest matching keep working regardless of the viewer's language); this
/// map only localises what is shown on screen. Keys are the exact French labels
/// from `interests.dart`. Missing entries fall back to the French key, and the
/// `fr` locale always returns the key verbatim (no entry needed).
const Map<String, Map<String, String>> _kInterestI18n = {
  // ─── Japan — categories ───────────────────────────────────────────────────
  'Manga & Anime': {
    'en': 'Manga & Anime', 'es': 'Manga y anime', 'de': 'Manga & Anime',
    'it': 'Manga e anime', 'pt': 'Mangá e anime', 'nl': 'Manga & anime',
    'ar': 'المانغا والأنمي', 'ru': 'Манга и аниме', 'zh': '漫画与动漫',
    'ja': '漫画・アニメ', 'ko': '만화 & 애니메이션',
  },
  'Cuisine': {
    'en': 'Food', 'es': 'Gastronomía', 'de': 'Küche', 'it': 'Cucina',
    'pt': 'Gastronomia', 'nl': 'Keuken', 'ar': 'المطبخ', 'ru': 'Кухня',
    'zh': '美食', 'ja': '料理', 'ko': '음식',
  },
  'Traditions': {
    'en': 'Traditions', 'es': 'Tradiciones', 'de': 'Traditionen',
    'it': 'Tradizioni', 'pt': 'Tradições', 'nl': 'Tradities',
    'ar': 'التقاليد', 'ru': 'Традиции', 'zh': '传统', 'ja': '伝統',
    'ko': '전통',
  },
  'Pop & Tech': {
    'en': 'Pop & Tech', 'es': 'Pop y tecnología', 'de': 'Pop & Technik',
    'it': 'Pop e tech', 'pt': 'Pop e tecnologia', 'nl': 'Pop & tech',
    'ar': 'البوب والتقنية', 'ru': 'Поп и технологии', 'zh': '流行与科技',
    'ja': 'ポップ＆テック', 'ko': '팝 & 테크',
  },
  'Voyage & Nature': {
    'en': 'Travel & Nature', 'es': 'Viajes y naturaleza',
    'de': 'Reisen & Natur', 'it': 'Viaggi e natura', 'pt': 'Viagem e natureza',
    'nl': 'Reizen & natuur', 'ar': 'السفر والطبيعة',
    'ru': 'Путешествия и природа', 'zh': '旅行与自然', 'ja': '旅行・自然',
    'ko': '여행 & 자연',
  },

  // ─── Japan — tags ─────────────────────────────────────────────────────────
  'Manga': {
    'en': 'Manga', 'es': 'Manga', 'de': 'Manga', 'it': 'Manga', 'pt': 'Mangá',
    'nl': 'Manga', 'ar': 'مانغا', 'ru': 'Манга', 'zh': '漫画', 'ja': '漫画',
    'ko': '만화',
  },
  'Anime': {
    'en': 'Anime', 'es': 'Anime', 'de': 'Anime', 'it': 'Anime', 'pt': 'Anime',
    'nl': 'Anime', 'ar': 'أنمي', 'ru': 'Аниме', 'zh': '动漫', 'ja': 'アニメ',
    'ko': '애니메이션',
  },
  'Studio Ghibli': {
    'en': 'Studio Ghibli', 'es': 'Studio Ghibli', 'de': 'Studio Ghibli',
    'it': 'Studio Ghibli', 'pt': 'Studio Ghibli', 'nl': 'Studio Ghibli',
    'ar': 'استوديو غيبلي', 'ru': 'Студия Гибли', 'zh': '吉卜力工作室',
    'ja': 'スタジオジブリ', 'ko': '스튜디오 지브리',
  },
  'One Piece': {
    'en': 'One Piece', 'es': 'One Piece', 'de': 'One Piece', 'it': 'One Piece',
    'pt': 'One Piece', 'nl': 'One Piece', 'ar': 'ون بيس', 'ru': 'Ван-Пис',
    'zh': '海贼王', 'ja': 'ワンピース', 'ko': '원피스',
  },
  'Naruto': {
    'en': 'Naruto', 'es': 'Naruto', 'de': 'Naruto', 'it': 'Naruto',
    'pt': 'Naruto', 'nl': 'Naruto', 'ar': 'ناروتو', 'ru': 'Наруто',
    'zh': '火影忍者', 'ja': 'ナルト', 'ko': '나루토',
  },
  'Dragon Ball': {
    'en': 'Dragon Ball', 'es': 'Dragon Ball', 'de': 'Dragon Ball',
    'it': 'Dragon Ball', 'pt': 'Dragon Ball', 'nl': 'Dragon Ball',
    'ar': 'دراغون بول', 'ru': 'Драгонболл', 'zh': '龙珠',
    'ja': 'ドラゴンボール', 'ko': '드래곤볼',
  },
  'Demon Slayer': {
    'en': 'Demon Slayer', 'es': 'Demon Slayer', 'de': 'Demon Slayer',
    'it': 'Demon Slayer', 'pt': 'Demon Slayer', 'nl': 'Demon Slayer',
    'ar': 'قاتل الشياطين', 'ru': 'Клинок, рассекающий демонов',
    'zh': '鬼灭之刃', 'ja': '鬼滅の刃', 'ko': '귀멸의 칼날',
  },
  'Cosplay': {
    'en': 'Cosplay', 'es': 'Cosplay', 'de': 'Cosplay', 'it': 'Cosplay',
    'pt': 'Cosplay', 'nl': 'Cosplay', 'ar': 'كوسبلاي', 'ru': 'Косплей',
    'zh': '角色扮演', 'ja': 'コスプレ', 'ko': '코스프레',
  },
  'Sushi': {
    'en': 'Sushi', 'es': 'Sushi', 'de': 'Sushi', 'it': 'Sushi', 'pt': 'Sushi',
    'nl': 'Sushi', 'ar': 'سوشي', 'ru': 'Суши', 'zh': '寿司', 'ja': '寿司',
    'ko': '스시',
  },
  'Ramen': {
    'en': 'Ramen', 'es': 'Ramen', 'de': 'Ramen', 'it': 'Ramen', 'pt': 'Ramen',
    'nl': 'Ramen', 'ar': 'رامن', 'ru': 'Рамен', 'zh': '拉面', 'ja': 'ラーメン',
    'ko': '라멘',
  },
  'Mochi': {
    'en': 'Mochi', 'es': 'Mochi', 'de': 'Mochi', 'it': 'Mochi', 'pt': 'Mochi',
    'nl': 'Mochi', 'ar': 'موتشي', 'ru': 'Моти', 'zh': '麻糬', 'ja': '餅',
    'ko': '모찌',
  },
  'Takoyaki': {
    'en': 'Takoyaki', 'es': 'Takoyaki', 'de': 'Takoyaki', 'it': 'Takoyaki',
    'pt': 'Takoyaki', 'nl': 'Takoyaki', 'ar': 'تاكوياكي', 'ru': 'Такояки',
    'zh': '章鱼烧', 'ja': 'たこ焼き', 'ko': '타코야키',
  },
  'Matcha': {
    'en': 'Matcha', 'es': 'Matcha', 'de': 'Matcha', 'it': 'Matcha',
    'pt': 'Matcha', 'nl': 'Matcha', 'ar': 'ماتشا', 'ru': 'Матча',
    'zh': '抹茶', 'ja': '抹茶', 'ko': '말차',
  },
  'Wagyū': {
    'en': 'Wagyū', 'es': 'Wagyū', 'de': 'Wagyū', 'it': 'Wagyū', 'pt': 'Wagyū',
    'nl': 'Wagyū', 'ar': 'واغيو', 'ru': 'Вагю', 'zh': '和牛', 'ja': '和牛',
    'ko': '와규',
  },
  'Tempura': {
    'en': 'Tempura', 'es': 'Tempura', 'de': 'Tempura', 'it': 'Tempura',
    'pt': 'Tempura', 'nl': 'Tempura', 'ar': 'تمبورا', 'ru': 'Темпура',
    'zh': '天妇罗', 'ja': '天ぷら', 'ko': '덴푸라',
  },
  'Okonomiyaki': {
    'en': 'Okonomiyaki', 'es': 'Okonomiyaki', 'de': 'Okonomiyaki',
    'it': 'Okonomiyaki', 'pt': 'Okonomiyaki', 'nl': 'Okonomiyaki',
    'ar': 'أوكونومياكي', 'ru': 'Окономияки', 'zh': '御好烧',
    'ja': 'お好み焼き', 'ko': '오코노미야키',
  },
  'Samouraïs': {
    'en': 'Samurai', 'es': 'Samuráis', 'de': 'Samurai', 'it': 'Samurai',
    'pt': 'Samurais', 'nl': 'Samoerai', 'ar': 'الساموراي', 'ru': 'Самураи',
    'zh': '武士', 'ja': '侍', 'ko': '사무라이',
  },
  'Ninjas': {
    'en': 'Ninjas', 'es': 'Ninjas', 'de': 'Ninjas', 'it': 'Ninja',
    'pt': 'Ninjas', 'nl': "Ninja's", 'ar': 'النينجا', 'ru': 'Ниндзя',
    'zh': '忍者', 'ja': '忍者', 'ko': '닌자',
  },
  'Geishas': {
    'en': 'Geishas', 'es': 'Geishas', 'de': 'Geishas', 'it': 'Geishe',
    'pt': 'Gueixas', 'nl': "Geisha's", 'ar': 'الغايشا', 'ru': 'Гейши',
    'zh': '艺伎', 'ja': '芸者', 'ko': '게이샤',
  },
  'Sakura': {
    'en': 'Cherry blossoms', 'es': 'Sakura', 'de': 'Kirschblüte',
    'it': 'Sakura', 'pt': 'Sakura', 'nl': 'Sakura', 'ar': 'أزهار الكرز',
    'ru': 'Сакура', 'zh': '樱花', 'ja': '桜', 'ko': '벚꽃',
  },
  'Onsen': {
    'en': 'Onsen', 'es': 'Onsen', 'de': 'Onsen', 'it': 'Onsen', 'pt': 'Onsen',
    'nl': 'Onsen', 'ar': 'أونسن', 'ru': 'Онсэн', 'zh': '温泉', 'ja': '温泉',
    'ko': '온천',
  },
  'Kimono': {
    'en': 'Kimono', 'es': 'Kimono', 'de': 'Kimono', 'it': 'Kimono',
    'pt': 'Quimono', 'nl': 'Kimono', 'ar': 'كيمونو', 'ru': 'Кимоно',
    'zh': '和服', 'ja': '着物', 'ko': '기모노',
  },
  'Sumo': {
    'en': 'Sumo', 'es': 'Sumo', 'de': 'Sumo', 'it': 'Sumo', 'pt': 'Sumô',
    'nl': 'Sumo', 'ar': 'سومو', 'ru': 'Сумо', 'zh': '相扑', 'ja': '相撲',
    'ko': '스모',
  },
  'Temples': {
    'en': 'Temples', 'es': 'Templos', 'de': 'Tempel', 'it': 'Templi',
    'pt': 'Templos', 'nl': 'Tempels', 'ar': 'المعابد', 'ru': 'Храмы',
    'zh': '寺庙', 'ja': '寺院', 'ko': '사원',
  },
  'Nintendo': {
    'en': 'Nintendo', 'es': 'Nintendo', 'de': 'Nintendo', 'it': 'Nintendo',
    'pt': 'Nintendo', 'nl': 'Nintendo', 'ar': 'نينتندو', 'ru': 'Nintendo',
    'zh': '任天堂', 'ja': '任天堂', 'ko': '닌텐도',
  },
  'Pokémon': {
    'en': 'Pokémon', 'es': 'Pokémon', 'de': 'Pokémon', 'it': 'Pokémon',
    'pt': 'Pokémon', 'nl': 'Pokémon', 'ar': 'بوكيمون', 'ru': 'Покемон',
    'zh': '宝可梦', 'ja': 'ポケモン', 'ko': '포켓몬',
  },
  'J-pop': {
    'en': 'J-pop', 'es': 'J-pop', 'de': 'J-pop', 'it': 'J-pop', 'pt': 'J-pop',
    'nl': 'J-pop', 'ar': 'جيه-بوب', 'ru': 'J-pop', 'zh': '日本流行音乐',
    'ja': 'J-POP', 'ko': '제이팝',
  },
  'Karaoké': {
    'en': 'Karaoke', 'es': 'Karaoke', 'de': 'Karaoke', 'it': 'Karaoke',
    'pt': 'Karaokê', 'nl': 'Karaoke', 'ar': 'كاريوكي', 'ru': 'Караоке',
    'zh': '卡拉OK', 'ja': 'カラオケ', 'ko': '노래방',
  },
  'Kawaii': {
    'en': 'Kawaii', 'es': 'Kawaii', 'de': 'Kawaii', 'it': 'Kawaii',
    'pt': 'Kawaii', 'nl': 'Kawaii', 'ar': 'كاواي', 'ru': 'Каваий',
    'zh': '卡哇伊', 'ja': 'かわいい', 'ko': '카와이',
  },
  'Vocaloid': {
    'en': 'Vocaloid', 'es': 'Vocaloid', 'de': 'Vocaloid', 'it': 'Vocaloid',
    'pt': 'Vocaloid', 'nl': 'Vocaloid', 'ar': 'فوكالويد', 'ru': 'Вокалоид',
    'zh': '虚拟歌手', 'ja': 'ボーカロイド', 'ko': '보컬로이드',
  },
  'Arcades': {
    'en': 'Arcades', 'es': 'Recreativas', 'de': 'Spielhallen',
    'it': 'Sale giochi', 'pt': 'Arcades', 'nl': 'Speelhallen',
    'ar': 'صالات الألعاب', 'ru': 'Аркады', 'zh': '电玩城',
    'ja': 'ゲームセンター', 'ko': '오락실',
  },
  'Robots': {
    'en': 'Robots', 'es': 'Robots', 'de': 'Roboter', 'it': 'Robot',
    'pt': 'Robôs', 'nl': 'Robots', 'ar': 'الروبوتات', 'ru': 'Роботы',
    'zh': '机器人', 'ja': 'ロボット', 'ko': '로봇',
  },
  'Mont Fuji': {
    'en': 'Mount Fuji', 'es': 'Monte Fuji', 'de': 'Fudschijama',
    'it': 'Monte Fuji', 'pt': 'Monte Fuji', 'nl': 'Fuji', 'ar': 'جبل فوجي',
    'ru': 'Фудзи', 'zh': '富士山', 'ja': '富士山', 'ko': '후지산',
  },
  'Tokyo': {
    'en': 'Tokyo', 'es': 'Tokio', 'de': 'Tokio', 'it': 'Tokyo', 'pt': 'Tóquio',
    'nl': 'Tokio', 'ar': 'طوكيو', 'ru': 'Токио', 'zh': '东京', 'ja': '東京',
    'ko': '도쿄',
  },
  'Kyoto': {
    'en': 'Kyoto', 'es': 'Kioto', 'de': 'Kyoto', 'it': 'Kyoto', 'pt': 'Quioto',
    'nl': 'Kyoto', 'ar': 'كيوتو', 'ru': 'Киото', 'zh': '京都', 'ja': '京都',
    'ko': '교토',
  },
  'Osaka': {
    'en': 'Osaka', 'es': 'Osaka', 'de': 'Osaka', 'it': 'Osaka', 'pt': 'Osaka',
    'nl': 'Osaka', 'ar': 'أوساكا', 'ru': 'Осака', 'zh': '大阪', 'ja': '大阪',
    'ko': '오사카',
  },
  'Jardins zen': {
    'en': 'Zen gardens', 'es': 'Jardines zen', 'de': 'Zen-Gärten',
    'it': 'Giardini zen', 'pt': 'Jardins zen', 'nl': 'Zentuinen',
    'ar': 'حدائق الزن', 'ru': 'Сады дзен', 'zh': '禅意庭园', 'ja': '禅庭',
    'ko': '젠 가든',
  },
  'Bonsaï': {
    'en': 'Bonsai', 'es': 'Bonsái', 'de': 'Bonsai', 'it': 'Bonsai',
    'pt': 'Bonsai', 'nl': 'Bonsai', 'ar': 'بونساي', 'ru': 'Бонсай',
    'zh': '盆栽', 'ja': '盆栽', 'ko': '분재',
  },
  'Calligraphie': {
    'en': 'Calligraphy', 'es': 'Caligrafía', 'de': 'Kalligrafie',
    'it': 'Calligrafia', 'pt': 'Caligrafia', 'nl': 'Kalligrafie',
    'ar': 'الخط', 'ru': 'Каллиграфия', 'zh': '书法', 'ja': '書道',
    'ko': '서예',
  },
  'Bambou': {
    'en': 'Bamboo', 'es': 'Bambú', 'de': 'Bambus', 'it': 'Bambù',
    'pt': 'Bambu', 'nl': 'Bamboe', 'ar': 'الخيزران', 'ru': 'Бамбук',
    'zh': '竹子', 'ja': '竹', 'ko': '대나무',
  },

  // ─── France — categories ──────────────────────────────────────────────────
  'Paris & Monuments': {
    'en': 'Paris & Landmarks', 'es': 'París y monumentos',
    'de': 'Paris & Sehenswürdigkeiten', 'it': 'Parigi e monumenti',
    'pt': 'Paris e monumentos', 'nl': 'Parijs & monumenten',
    'ar': 'باريس والمعالم', 'ru': 'Париж и достопримечательности',
    'zh': '巴黎与地标', 'ja': 'パリと名所', 'ko': '파리 & 명소',
  },
  'Gastronomie': {
    'en': 'Gastronomy', 'es': 'Gastronomía', 'de': 'Gastronomie',
    'it': 'Gastronomia', 'pt': 'Gastronomia', 'nl': 'Gastronomie',
    'ar': 'فنون الطهي', 'ru': 'Гастрономия', 'zh': '美食', 'ja': '美食',
    'ko': '미식',
  },
  'Vins & Café': {
    'en': 'Wine & Café', 'es': 'Vinos y café', 'de': 'Wein & Café',
    'it': 'Vini e caffè', 'pt': 'Vinhos e café', 'nl': 'Wijn & café',
    'ar': 'النبيذ والمقاهي', 'ru': 'Вино и кофе', 'zh': '葡萄酒与咖啡',
    'ja': 'ワインとカフェ', 'ko': '와인 & 카페',
  },
  'Mode & Luxe': {
    'en': 'Fashion & Luxury', 'es': 'Moda y lujo', 'de': 'Mode & Luxus',
    'it': 'Moda e lusso', 'pt': 'Moda e luxo', 'nl': 'Mode & luxe',
    'ar': 'الموضة والرفاهية', 'ru': 'Мода и роскошь', 'zh': '时尚与奢华',
    'ja': 'ファッション・ラグジュアリー', 'ko': '패션 & 럭셔리',
  },
  'Art & Culture': {
    'en': 'Art & Culture', 'es': 'Arte y cultura', 'de': 'Kunst & Kultur',
    'it': 'Arte e cultura', 'pt': 'Arte e cultura', 'nl': 'Kunst & cultuur',
    'ar': 'الفن والثقافة', 'ru': 'Искусство и культура', 'zh': '艺术与文化',
    'ja': '芸術・文化', 'ko': '예술 & 문화',
  },
  'Art de vivre': {
    'en': 'Art of living', 'es': 'Arte de vivir', 'de': 'Lebenskunst',
    'it': 'Arte di vivere', 'pt': 'Arte de viver', 'nl': 'Levenskunst',
    'ar': 'فن العيش', 'ru': 'Искусство жить', 'zh': '生活艺术',
    'ja': '暮らしの美学', 'ko': '삶의 예술',
  },

  // ─── France — tags ────────────────────────────────────────────────────────
  'Tour Eiffel': {
    'en': 'Eiffel Tower', 'es': 'Torre Eiffel', 'de': 'Eiffelturm',
    'it': 'Torre Eiffel', 'pt': 'Torre Eiffel', 'nl': 'Eiffeltoren',
    'ar': 'برج إيفل', 'ru': 'Эйфелева башня', 'zh': '埃菲尔铁塔',
    'ja': 'エッフェル塔', 'ko': '에펠탑',
  },
  'Paris': {
    'en': 'Paris', 'es': 'París', 'de': 'Paris', 'it': 'Parigi', 'pt': 'Paris',
    'nl': 'Parijs', 'ar': 'باريس', 'ru': 'Париж', 'zh': '巴黎', 'ja': 'パリ',
    'ko': '파리',
  },
  'Versailles': {
    'en': 'Versailles', 'es': 'Versalles', 'de': 'Versailles',
    'it': 'Versailles', 'pt': 'Versalhes', 'nl': 'Versailles', 'ar': 'فرساي',
    'ru': 'Версаль', 'zh': '凡尔赛', 'ja': 'ヴェルサイユ', 'ko': '베르사유',
  },
  'Mont-Saint-Michel': {
    'en': 'Mont-Saint-Michel', 'es': 'Mont-Saint-Michel',
    'de': 'Mont-Saint-Michel', 'it': 'Mont-Saint-Michel',
    'pt': 'Mont-Saint-Michel', 'nl': 'Mont-Saint-Michel',
    'ar': 'مون سان ميشيل', 'ru': 'Мон-Сен-Мишель', 'zh': '圣米歇尔山',
    'ja': 'モン・サン＝ミシェル', 'ko': '몽생미셸',
  },
  'Notre-Dame': {
    'en': 'Notre-Dame', 'es': 'Notre-Dame', 'de': 'Notre-Dame',
    'it': 'Notre-Dame', 'pt': 'Notre-Dame', 'nl': 'Notre-Dame',
    'ar': 'نوتردام', 'ru': 'Нотр-Дам', 'zh': '巴黎圣母院',
    'ja': 'ノートルダム', 'ko': '노트르담',
  },
  'Arc de Triomphe': {
    'en': 'Arc de Triomphe', 'es': 'Arco del Triunfo', 'de': 'Triumphbogen',
    'it': 'Arco di Trionfo', 'pt': 'Arco do Triunfo', 'nl': 'Arc de Triomphe',
    'ar': 'قوس النصر', 'ru': 'Триумфальная арка', 'zh': '凯旋门',
    'ja': '凱旋門', 'ko': '개선문',
  },
  'Châteaux': {
    'en': 'Castles', 'es': 'Castillos', 'de': 'Schlösser', 'it': 'Castelli',
    'pt': 'Castelos', 'nl': 'Kastelen', 'ar': 'القصور', 'ru': 'Замки',
    'zh': '城堡', 'ja': '城', 'ko': '성',
  },
  'Croissant': {
    'en': 'Croissant', 'es': 'Cruasán', 'de': 'Croissant', 'it': 'Croissant',
    'pt': 'Croissant', 'nl': 'Croissant', 'ar': 'كرواسون', 'ru': 'Круассан',
    'zh': '可颂', 'ja': 'クロワッサン', 'ko': '크루아상',
  },
  'Baguette': {
    'en': 'Baguette', 'es': 'Baguette', 'de': 'Baguette', 'it': 'Baguette',
    'pt': 'Baguete', 'nl': 'Stokbrood', 'ar': 'باغيت', 'ru': 'Багет',
    'zh': '法棍', 'ja': 'バゲット', 'ko': '바게트',
  },
  'Fromage': {
    'en': 'Cheese', 'es': 'Queso', 'de': 'Käse', 'it': 'Formaggio',
    'pt': 'Queijo', 'nl': 'Kaas', 'ar': 'الجبن', 'ru': 'Сыр', 'zh': '奶酪',
    'ja': 'チーズ', 'ko': '치즈',
  },
  'Macarons': {
    'en': 'Macarons', 'es': 'Macarons', 'de': 'Macarons', 'it': 'Macaron',
    'pt': 'Macarons', 'nl': 'Macarons', 'ar': 'ماكارون', 'ru': 'Макаруны',
    'zh': '马卡龙', 'ja': 'マカロン', 'ko': '마카롱',
  },
  'Crêpes': {
    'en': 'Crêpes', 'es': 'Crepes', 'de': 'Crêpes', 'it': 'Crêpe',
    'pt': 'Crepes', 'nl': 'Crêpes', 'ar': 'كريب', 'ru': 'Блинчики',
    'zh': '可丽饼', 'ja': 'クレープ', 'ko': '크레프',
  },
  'Pâtisserie': {
    'en': 'Pastries', 'es': 'Repostería', 'de': 'Patisserie',
    'it': 'Pasticceria', 'pt': 'Pastelaria', 'nl': 'Patisserie',
    'ar': 'الحلويات', 'ru': 'Выпечка', 'zh': '法式糕点', 'ja': 'パティスリー',
    'ko': '파티스리',
  },
  'Escargots': {
    'en': 'Escargots', 'es': 'Caracoles', 'de': 'Schnecken', 'it': 'Lumache',
    'pt': 'Escargots', 'nl': 'Slakken', 'ar': 'الحلزون', 'ru': 'Улитки',
    'zh': '法式蜗牛', 'ja': 'エスカルゴ', 'ko': '에스카르고',
  },
  'Foie gras': {
    'en': 'Foie gras', 'es': 'Foie gras', 'de': 'Foie gras', 'it': 'Foie gras',
    'pt': 'Foie gras', 'nl': 'Foie gras', 'ar': 'فوا غرا', 'ru': 'Фуа-гра',
    'zh': '鹅肝', 'ja': 'フォアグラ', 'ko': '푸아그라',
  },
  'Vin': {
    'en': 'Wine', 'es': 'Vino', 'de': 'Wein', 'it': 'Vino', 'pt': 'Vinho',
    'nl': 'Wijn', 'ar': 'النبيذ', 'ru': 'Вино', 'zh': '葡萄酒', 'ja': 'ワイン',
    'ko': '와인',
  },
  'Champagne': {
    'en': 'Champagne', 'es': 'Champán', 'de': 'Champagner', 'it': 'Champagne',
    'pt': 'Champanhe', 'nl': 'Champagne', 'ar': 'الشمبانيا',
    'ru': 'Шампанское', 'zh': '香槟', 'ja': 'シャンパン', 'ko': '샴페인',
  },
  'Bordeaux': {
    'en': 'Bordeaux', 'es': 'Burdeos', 'de': 'Bordeaux', 'it': 'Bordeaux',
    'pt': 'Bordéus', 'nl': 'Bordeaux', 'ar': 'بوردو', 'ru': 'Бордо',
    'zh': '波尔多', 'ja': 'ボルドー', 'ko': '보르도',
  },
  'Café': {
    'en': 'Coffee', 'es': 'Café', 'de': 'Kaffee', 'it': 'Caffè', 'pt': 'Café',
    'nl': 'Koffie', 'ar': 'القهوة', 'ru': 'Кофе', 'zh': '咖啡', 'ja': 'カフェ',
    'ko': '카페',
  },
  'Bistrot': {
    'en': 'Bistro', 'es': 'Bistró', 'de': 'Bistro', 'it': 'Bistrot',
    'pt': 'Bistrô', 'nl': 'Bistro', 'ar': 'بيسترو', 'ru': 'Бистро',
    'zh': '小酒馆', 'ja': 'ビストロ', 'ko': '비스트로',
  },
  'Apéro': {
    'en': 'Apéritif', 'es': 'Aperitivo', 'de': 'Aperitif', 'it': 'Aperitivo',
    'pt': 'Aperitivo', 'nl': 'Aperitief', 'ar': 'مقبلات', 'ru': 'Аперитив',
    'zh': '餐前酒', 'ja': 'アペリティフ', 'ko': '아페리티프',
  },
  'Mode': {
    'en': 'Fashion', 'es': 'Moda', 'de': 'Mode', 'it': 'Moda', 'pt': 'Moda',
    'nl': 'Mode', 'ar': 'الموضة', 'ru': 'Мода', 'zh': '时尚',
    'ja': 'ファッション', 'ko': '패션',
  },
  'Haute couture': {
    'en': 'Haute couture', 'es': 'Alta costura', 'de': 'Haute Couture',
    'it': 'Alta moda', 'pt': 'Alta-costura', 'nl': 'Haute couture',
    'ar': 'الأزياء الراقية', 'ru': 'Высокая мода', 'zh': '高级定制',
    'ja': 'オートクチュール', 'ko': '오트 쿠튀르',
  },
  'Parfum': {
    'en': 'Perfume', 'es': 'Perfume', 'de': 'Parfum', 'it': 'Profumo',
    'pt': 'Perfume', 'nl': 'Parfum', 'ar': 'العطور', 'ru': 'Парфюм',
    'zh': '香水', 'ja': '香水', 'ko': '향수',
  },
  'Luxe': {
    'en': 'Luxury', 'es': 'Lujo', 'de': 'Luxus', 'it': 'Lusso', 'pt': 'Luxo',
    'nl': 'Luxe', 'ar': 'الرفاهية', 'ru': 'Роскошь', 'zh': '奢华',
    'ja': 'ラグジュアリー', 'ko': '럭셔리',
  },
  'Élégance': {
    'en': 'Elegance', 'es': 'Elegancia', 'de': 'Eleganz', 'it': 'Eleganza',
    'pt': 'Elegância', 'nl': 'Elegantie', 'ar': 'الأناقة',
    'ru': 'Элегантность', 'zh': '优雅', 'ja': 'エレガンス', 'ko': '우아함',
  },
  'Bijoux': {
    'en': 'Jewellery', 'es': 'Joyas', 'de': 'Schmuck', 'it': 'Gioielli',
    'pt': 'Joias', 'nl': 'Sieraden', 'ar': 'المجوهرات', 'ru': 'Украшения',
    'zh': '珠宝', 'ja': 'ジュエリー', 'ko': '주얼리',
  },
  'Louvre': {
    'en': 'Louvre', 'es': 'Louvre', 'de': 'Louvre', 'it': 'Louvre',
    'pt': 'Louvre', 'nl': 'Louvre', 'ar': 'اللوفر', 'ru': 'Лувр',
    'zh': '卢浮宫', 'ja': 'ルーヴル', 'ko': '루브르',
  },
  'Impressionnisme': {
    'en': 'Impressionism', 'es': 'Impresionismo', 'de': 'Impressionismus',
    'it': 'Impressionismo', 'pt': 'Impressionismo', 'nl': 'Impressionisme',
    'ar': 'الانطباعية', 'ru': 'Импрессионизм', 'zh': '印象派',
    'ja': '印象派', 'ko': '인상주의',
  },
  'Monet': {
    'en': 'Monet', 'es': 'Monet', 'de': 'Monet', 'it': 'Monet', 'pt': 'Monet',
    'nl': 'Monet', 'ar': 'مونيه', 'ru': 'Моне', 'zh': '莫奈', 'ja': 'モネ',
    'ko': '모네',
  },
  'Cinéma': {
    'en': 'Cinema', 'es': 'Cine', 'de': 'Kino', 'it': 'Cinema', 'pt': 'Cinema',
    'nl': 'Cinema', 'ar': 'السينما', 'ru': 'Кино', 'zh': '电影', 'ja': '映画',
    'ko': '영화',
  },
  'Littérature': {
    'en': 'Literature', 'es': 'Literatura', 'de': 'Literatur',
    'it': 'Letteratura', 'pt': 'Literatura', 'nl': 'Literatuur',
    'ar': 'الأدب', 'ru': 'Литература', 'zh': '文学', 'ja': '文学',
    'ko': '문학',
  },
  'Musées': {
    'en': 'Museums', 'es': 'Museos', 'de': 'Museen', 'it': 'Musei',
    'pt': 'Museus', 'nl': 'Musea', 'ar': 'المتاحف', 'ru': 'Музеи',
    'zh': '博物馆', 'ja': '美術館', 'ko': '박물관',
  },
  'Théâtre': {
    'en': 'Theatre', 'es': 'Teatro', 'de': 'Theater', 'it': 'Teatro',
    'pt': 'Teatro', 'nl': 'Theater', 'ar': 'المسرح', 'ru': 'Театр',
    'zh': '戏剧', 'ja': '演劇', 'ko': '연극',
  },
  'Architecture': {
    'en': 'Architecture', 'es': 'Arquitectura', 'de': 'Architektur',
    'it': 'Architettura', 'pt': 'Arquitetura', 'nl': 'Architectuur',
    'ar': 'العمارة', 'ru': 'Архитектура', 'zh': '建筑', 'ja': '建築',
    'ko': '건축',
  },
  'Romance': {
    'en': 'Romance', 'es': 'Romance', 'de': 'Romantik', 'it': 'Romanticismo',
    'pt': 'Romance', 'nl': 'Romantiek', 'ar': 'الرومانسية', 'ru': 'Романтика',
    'zh': '浪漫', 'ja': 'ロマンス', 'ko': '로맨스',
  },
  'Terrasses': {
    'en': 'Terraces', 'es': 'Terrazas', 'de': 'Terrassen', 'it': 'Terrazze',
    'pt': 'Esplanadas', 'nl': 'Terrassen', 'ar': 'الشرفات', 'ru': 'Террасы',
    'zh': '露天座', 'ja': 'テラス', 'ko': '테라스',
  },
  'Marchés': {
    'en': 'Markets', 'es': 'Mercados', 'de': 'Märkte', 'it': 'Mercati',
    'pt': 'Mercados', 'nl': 'Markten', 'ar': 'الأسواق', 'ru': 'Рынки',
    'zh': '集市', 'ja': '市場', 'ko': '시장',
  },
  'Flâner': {
    'en': 'Strolling', 'es': 'Pasear', 'de': 'Flanieren', 'it': 'Passeggiare',
    'pt': 'Passear', 'nl': 'Slenteren', 'ar': 'التنزه', 'ru': 'Прогулки',
    'zh': '漫步', 'ja': '散策', 'ko': '산책',
  },
  'Provence': {
    'en': 'Provence', 'es': 'Provenza', 'de': 'Provence', 'it': 'Provenza',
    'pt': 'Provença', 'nl': 'Provence', 'ar': 'بروفانس', 'ru': 'Прованс',
    'zh': '普罗旺斯', 'ja': 'プロヴァンス', 'ko': '프로방스',
  },
  "Côte d'Azur": {
    'en': 'French Riviera', 'es': 'Costa Azul', 'de': 'Côte d’Azur',
    'it': 'Costa Azzurra', 'pt': 'Riviera Francesa', 'nl': 'Côte d’Azur',
    'ar': 'الريفييرا الفرنسية', 'ru': 'Лазурный берег', 'zh': '蔚蓝海岸',
    'ja': 'コート・ダジュール', 'ko': '코트다쥐르',
  },

  // ─── Universal taxonomy — categories ───────────────────────────────────────
  'Sport': {
    'en': 'Sport', 'es': 'Deporte', 'de': 'Sport', 'it': 'Sport',
    'pt': 'Esporte', 'nl': 'Sport', 'ar': 'الرياضة', 'ru': 'Спорт',
    'zh': '运动', 'ja': 'スポーツ', 'ko': '스포츠',
  },
  'Musique': {
    'en': 'Music', 'es': 'Música', 'de': 'Musik', 'it': 'Musica',
    'pt': 'Música', 'nl': 'Muziek', 'ar': 'الموسيقى', 'ru': 'Музыка',
    'zh': '音乐', 'ja': '音楽', 'ko': '음악',
  },
  'Gaming': {
    'en': 'Gaming', 'es': 'Videojuegos', 'de': 'Gaming', 'it': 'Gaming',
    'pt': 'Games', 'nl': 'Gaming', 'ar': 'الألعاب', 'ru': 'Игры',
    'zh': '游戏', 'ja': 'ゲーム', 'ko': '게임',
  },
  'Divertissement': {
    'en': 'Entertainment', 'es': 'Entretenimiento', 'de': 'Unterhaltung',
    'it': 'Intrattenimento', 'pt': 'Entretenimento', 'nl': 'Entertainment',
    'ar': 'الترفيه', 'ru': 'Развлечения', 'zh': '娱乐', 'ja': 'エンタメ',
    'ko': '엔터테인먼트',
  },
  'Voyage': {
    'en': 'Travel', 'es': 'Viajes', 'de': 'Reisen', 'it': 'Viaggi',
    'pt': 'Viagem', 'nl': 'Reizen', 'ar': 'السفر', 'ru': 'Путешествия',
    'zh': '旅行', 'ja': '旅行', 'ko': '여행',
  },
  'Nature & Bien-être': {
    'en': 'Nature & Wellness', 'es': 'Naturaleza y bienestar',
    'de': 'Natur & Wellness', 'it': 'Natura e benessere',
    'pt': 'Natureza e bem-estar', 'nl': 'Natuur & welzijn',
    'ar': 'الطبيعة والعافية', 'ru': 'Природа и велнес', 'zh': '自然与养生',
    'ja': '自然・ウェルネス', 'ko': '자연 & 웰빙',
  },
  'Lifestyle': {
    'en': 'Lifestyle', 'es': 'Estilo de vida', 'de': 'Lifestyle',
    'it': 'Stile di vita', 'pt': 'Estilo de vida', 'nl': 'Lifestyle',
    'ar': 'نمط الحياة', 'ru': 'Стиль жизни', 'zh': '生活方式',
    'ja': 'ライフスタイル', 'ko': '라이프스타일',
  },
  'Ambition': {
    'en': 'Ambition', 'es': 'Ambición', 'de': 'Ambition', 'it': 'Ambizione',
    'pt': 'Ambição', 'nl': 'Ambitie', 'ar': 'الطموح', 'ru': 'Амбиции',
    'zh': '志向', 'ja': '向上心', 'ko': '야망',
  },

  // ─── Universal taxonomy — new tags ─────────────────────────────────────────
  'Football': {
    'en': 'Football', 'es': 'Fútbol', 'de': 'Fußball', 'it': 'Calcio',
    'pt': 'Futebol', 'nl': 'Voetbal', 'ar': 'كرة القدم', 'ru': 'Футбол',
    'zh': '足球', 'ja': 'サッカー', 'ko': '축구',
  },
  'Basketball': {
    'en': 'Basketball', 'es': 'Baloncesto', 'de': 'Basketball',
    'it': 'Pallacanestro', 'pt': 'Basquete', 'nl': 'Basketbal',
    'ar': 'كرة السلة', 'ru': 'Баскетбол', 'zh': '篮球', 'ja': 'バスケ',
    'ko': '농구',
  },
  'Tennis': {
    'en': 'Tennis', 'es': 'Tenis', 'de': 'Tennis', 'it': 'Tennis',
    'pt': 'Tênis', 'nl': 'Tennis', 'ar': 'التنس', 'ru': 'Теннис',
    'zh': '网球', 'ja': 'テニス', 'ko': '테니스',
  },
  'MMA': {
    'en': 'MMA', 'es': 'MMA', 'de': 'MMA', 'it': 'MMA', 'pt': 'MMA',
    'nl': 'MMA', 'ar': 'الفنون القتالية المختلطة', 'ru': 'ММА',
    'zh': '综合格斗', 'ja': '総合格闘技', 'ko': '종합격투기',
  },
  'Formule 1': {
    'en': 'Formula 1', 'es': 'Fórmula 1', 'de': 'Formel 1',
    'it': 'Formula 1', 'pt': 'Fórmula 1', 'nl': 'Formule 1',
    'ar': 'فورمولا 1', 'ru': 'Формула-1', 'zh': '一级方程式赛车', 'ja': 'F1',
    'ko': '포뮬러 1',
  },
  'Course à pied': {
    'en': 'Running', 'es': 'Running', 'de': 'Laufen', 'it': 'Corsa',
    'pt': 'Corrida', 'nl': 'Hardlopen', 'ar': 'الجري', 'ru': 'Бег',
    'zh': '跑步', 'ja': 'ランニング', 'ko': '러닝',
  },
  'Musculation': {
    'en': 'Weightlifting', 'es': 'Musculación', 'de': 'Krafttraining',
    'it': 'Palestra', 'pt': 'Musculação', 'nl': 'Krachttraining',
    'ar': 'كمال الأجسام', 'ru': 'Силовые тренировки', 'zh': '健身',
    'ja': '筋トレ', 'ko': '웨이트트레이닝',
  },
  'Yoga': {
    'en': 'Yoga', 'es': 'Yoga', 'de': 'Yoga', 'it': 'Yoga', 'pt': 'Yoga',
    'nl': 'Yoga', 'ar': 'اليوغا', 'ru': 'Йога', 'zh': '瑜伽', 'ja': 'ヨガ',
    'ko': '요가',
  },
  'Rap': {
    'en': 'Rap', 'es': 'Rap', 'de': 'Rap', 'it': 'Rap', 'pt': 'Rap',
    'nl': 'Rap', 'ar': 'الراب', 'ru': 'Рэп', 'zh': '说唱', 'ja': 'ラップ',
    'ko': '랩',
  },
  'R&B': {
    'en': 'R&B', 'es': 'R&B', 'de': 'R&B', 'it': 'R&B', 'pt': 'R&B',
    'nl': 'R&B', 'ar': 'آر أند بي', 'ru': 'Ар-н-би', 'zh': 'R&B',
    'ja': 'R&B', 'ko': 'R&B',
  },
  'K-pop': {
    'en': 'K-pop', 'es': 'K-pop', 'de': 'K-pop', 'it': 'K-pop', 'pt': 'K-pop',
    'nl': 'K-pop', 'ar': 'كي بوب', 'ru': 'K-pop', 'zh': 'K-pop', 'ja': 'K-POP',
    'ko': '케이팝',
  },
  'Rock': {
    'en': 'Rock', 'es': 'Rock', 'de': 'Rock', 'it': 'Rock', 'pt': 'Rock',
    'nl': 'Rock', 'ar': 'الروك', 'ru': 'Рок', 'zh': '摇滚', 'ja': 'ロック',
    'ko': '록',
  },
  'Afrobeats': {
    'en': 'Afrobeats', 'es': 'Afrobeats', 'de': 'Afrobeats',
    'it': 'Afrobeats', 'pt': 'Afrobeats', 'nl': 'Afrobeats',
    'ar': 'أفروبيتس', 'ru': 'Афробит', 'zh': '非洲节拍', 'ja': 'アフロビーツ',
    'ko': '아프로비트',
  },
  'Compétitif': {
    'en': 'Competitive', 'es': 'Competitivo', 'de': 'Kompetitiv',
    'it': 'Competitivo', 'pt': 'Competitivo', 'nl': 'Competitief',
    'ar': 'تنافسي', 'ru': 'Соревновательный', 'zh': '竞技', 'ja': '競技志向',
    'ko': '경쟁전',
  },
  'Casual': {
    'en': 'Casual', 'es': 'Casual', 'de': 'Casual', 'it': 'Casual',
    'pt': 'Casual', 'nl': 'Casual', 'ar': 'عرضي', 'ru': 'Кэжуал',
    'zh': '休闲', 'ja': 'カジュアル', 'ko': '캐주얼',
  },
  'PlayStation': {
    'en': 'PlayStation', 'es': 'PlayStation', 'de': 'PlayStation',
    'it': 'PlayStation', 'pt': 'PlayStation', 'nl': 'PlayStation',
    'ar': 'بلايستيشن', 'ru': 'PlayStation', 'zh': 'PlayStation',
    'ja': 'プレイステーション', 'ko': '플레이스테이션',
  },
  'PC': {
    'en': 'PC', 'es': 'PC', 'de': 'PC', 'it': 'PC', 'pt': 'PC', 'nl': 'PC',
    'ar': 'الحاسوب', 'ru': 'ПК', 'zh': '电脑', 'ja': 'PC', 'ko': 'PC',
  },
  'Mobile': {
    'en': 'Mobile', 'es': 'Móvil', 'de': 'Mobile', 'it': 'Mobile',
    'pt': 'Celular', 'nl': 'Mobiel', 'ar': 'الجوال', 'ru': 'Мобильные игры',
    'zh': '手游', 'ja': 'モバイル', 'ko': '모바일',
  },
  'Séries': {
    'en': 'TV Shows', 'es': 'Series', 'de': 'Serien', 'it': 'Serie TV',
    'pt': 'Séries', 'nl': 'Series', 'ar': 'المسلسلات', 'ru': 'Сериалы',
    'zh': '剧集', 'ja': 'ドラマ', 'ko': '드라마',
  },
  'Randonnée': {
    'en': 'Hiking', 'es': 'Senderismo', 'de': 'Wandern',
    'it': 'Escursionismo', 'pt': 'Trilhas', 'nl': 'Wandelen',
    'ar': 'المشي لمسافات طويلة', 'ru': 'Пешие походы', 'zh': '徒步',
    'ja': 'ハイキング', 'ko': '하이킹',
  },
  'Nature': {
    'en': 'Nature', 'es': 'Naturaleza', 'de': 'Natur', 'it': 'Natura',
    'pt': 'Natureza', 'nl': 'Natuur', 'ar': 'الطبيعة', 'ru': 'Природа',
    'zh': '自然', 'ja': '自然', 'ko': '자연',
  },
  'Entrepreneuriat': {
    'en': 'Entrepreneurship', 'es': 'Emprendimiento',
    'de': 'Unternehmertum', 'it': 'Imprenditoria', 'pt': 'Empreendedorismo',
    'nl': 'Ondernemerschap', 'ar': 'ريادة الأعمال', 'ru': 'Предпринимательство',
    'zh': '创业', 'ja': '起業', 'ko': '창업',
  },
  'Startups': {
    'en': 'Startups', 'es': 'Startups', 'de': 'Startups', 'it': 'Startup',
    'pt': 'Startups', 'nl': 'Startups', 'ar': 'الشركات الناشئة',
    'ru': 'Стартапы', 'zh': '初创公司', 'ja': 'スタートアップ', 'ko': '스타트업',
  },
  'Tech': {
    'en': 'Tech', 'es': 'Tecnología', 'de': 'Technik', 'it': 'Tecnologia',
    'pt': 'Tecnologia', 'nl': 'Tech', 'ar': 'التقنية', 'ru': 'Технологии',
    'zh': '科技', 'ja': 'テック', 'ko': '테크',
  },
  'Finance': {
    'en': 'Finance', 'es': 'Finanzas', 'de': 'Finanzen', 'it': 'Finanza',
    'pt': 'Finanças', 'nl': 'Financiën', 'ar': 'المالية', 'ru': 'Финансы',
    'zh': '金融', 'ja': '金融', 'ko': '금융',
  },
  'Investissement': {
    'en': 'Investing', 'es': 'Inversión', 'de': 'Investieren',
    'it': 'Investimenti', 'pt': 'Investimentos', 'nl': 'Beleggen',
    'ar': 'الاستثمار', 'ru': 'Инвестиции', 'zh': '投资', 'ja': '投資',
    'ko': '투자',
  },
  'Études': {
    'en': 'Studies', 'es': 'Estudios', 'de': 'Studium', 'it': 'Studi',
    'pt': 'Estudos', 'nl': 'Studie', 'ar': 'الدراسة', 'ru': 'Учёба',
    'zh': '学业', 'ja': '勉強', 'ko': '공부',
  },
  'Carrière': {
    'en': 'Career', 'es': 'Carrera', 'de': 'Karriere', 'it': 'Carriera',
    'pt': 'Carreira', 'nl': 'Carrière', 'ar': 'المسار المهني', 'ru': 'Карьера',
    'zh': '职业发展', 'ja': 'キャリア', 'ko': '커리어',
  },
  // ─── Pins des 10 familles ─────────────────────────────────────────────
  'Célébrités & Pop Culture': {
    'en': 'Celebrities & Pop Culture', 'es': 'Famosos y cultura pop', 'de': 'Stars & Popkultur', 'it': 'Celebrità e cultura pop', 'pt': 'Celebridades e cultura pop', 'nl': 'Sterren & popcultuur', 'ar': 'المشاهير وثقافة البوب', 'ru': 'Звёзды и поп-культура', 'zh': '名人与流行文化', 'ja': 'セレブ・ポップカルチャー', 'ko': '셀럽 & 팝 컬처',
  },
  'Sports': {
    'en': 'Sports', 'es': 'Deportes', 'de': 'Sport', 'it': 'Sport', 'pt': 'Desportos', 'nl': 'Sport', 'ar': 'الرياضة', 'ru': 'Спорт', 'zh': '运动', 'ja': 'スポーツ', 'ko': '스포츠',
  },
  'Lifestyle & personnalité': {
    'en': 'Lifestyle & personality', 'es': 'Estilo de vida y personalidad', 'de': 'Lifestyle & Persönlichkeit', 'it': 'Stile di vita e personalità', 'pt': 'Estilo de vida e personalidade', 'nl': 'Lifestyle & persoonlijkheid', 'ar': 'نمط الحياة والشخصية', 'ru': 'Стиль жизни и характер', 'zh': '生活方式与性格', 'ja': 'ライフスタイル・性格', 'ko': '라이프스타일 & 성격',
  },
  'Cinéma, séries & anime': {
    'en': 'Movies, series & anime', 'es': 'Cine, series y anime', 'de': 'Filme, Serien & Anime', 'it': 'Cinema, serie e anime', 'pt': 'Cinema, séries e anime', 'nl': 'Films, series & anime', 'ar': 'السينما والمسلسلات والأنمي', 'ru': 'Кино, сериалы и аниме', 'zh': '电影、剧集与动漫', 'ja': '映画・ドラマ・アニメ', 'ko': '영화, 시리즈 & 애니',
  },
  'Voyage & découverte': {
    'en': 'Travel & discovery', 'es': 'Viajes y descubrimiento', 'de': 'Reisen & Entdecken', 'it': 'Viaggi e scoperta', 'pt': 'Viagens e descobertas', 'nl': 'Reizen & ontdekken', 'ar': 'السفر والاكتشاف', 'ru': 'Путешествия и открытия', 'zh': '旅行与探索', 'ja': '旅行・発見', 'ko': '여행 & 탐험',
  },
  'Gastronomie & sorties': {
    'en': 'Food & going out', 'es': 'Gastronomía y salidas', 'de': 'Essen & Ausgehen', 'it': 'Cibo e uscite', 'pt': 'Comida e saídas', 'nl': 'Eten & uitgaan', 'ar': 'الطعام والخروج', 'ru': 'Еда и прогулки', 'zh': '美食与外出', 'ja': 'グルメ・お出かけ', 'ko': '음식 & 나들이',
  },
  'Créativité & passions': {
    'en': 'Creativity & passions', 'es': 'Creatividad y pasiones', 'de': 'Kreativität & Leidenschaften', 'it': 'Creatività e passioni', 'pt': 'Criatividade e paixões', 'nl': 'Creativiteit & passies', 'ar': 'الإبداع والشغف', 'ru': 'Творчество и увлечения', 'zh': '创意与爱好', 'ja': '創作・趣味', 'ko': '창작 & 취미',
  },
  'Business & technologie': {
    'en': 'Business & technology', 'es': 'Negocios y tecnología', 'de': 'Business & Technik', 'it': 'Business e tecnologia', 'pt': 'Negócios e tecnologia', 'nl': 'Business & technologie', 'ar': 'الأعمال والتقنية', 'ru': 'Бизнес и технологии', 'zh': '商业与科技', 'ja': 'ビジネス・テクノロジー', 'ko': '비즈니스 & 기술',
  },
  'Musique latine': {
    'en': 'Latin music', 'es': 'Música latina', 'de': 'Latin-Musik', 'it': 'Musica latina', 'pt': 'Música latina', 'nl': 'Latin-muziek', 'ar': 'موسيقى لاتينية', 'ru': 'Латиноамериканская музыка', 'zh': '拉丁音乐', 'ja': 'ラテン音楽', 'ko': '라틴 음악',
  },
  'Reality TV': {
    'en': 'Reality TV', 'es': 'Telerrealidad', 'de': 'Reality-TV', 'it': 'Reality TV', 'pt': 'Reality shows', 'nl': 'Reality-tv', 'ar': 'تلفزيون الواقع', 'ru': 'Реалити-шоу', 'zh': '真人秀', 'ja': 'リアリティ番組', 'ko': '리얼리티 TV',
  },
  'Boxe': {
    'en': 'Boxing', 'es': 'Boxeo', 'de': 'Boxen', 'it': 'Pugilato', 'pt': 'Boxe', 'nl': 'Boksen', 'ar': 'الملاكمة', 'ru': 'Бокс', 'zh': '拳击', 'ja': 'ボクシング', 'ko': '복싱',
  },
  'Natation': {
    'en': 'Swimming', 'es': 'Natación', 'de': 'Schwimmen', 'it': 'Nuoto', 'pt': 'Natação', 'nl': 'Zwemmen', 'ar': 'السباحة', 'ru': 'Плавание', 'zh': '游泳', 'ja': '水泳', 'ko': '수영',
  },
  'Cyclisme': {
    'en': 'Cycling', 'es': 'Ciclismo', 'de': 'Radfahren', 'it': 'Ciclismo', 'pt': 'Ciclismo', 'nl': 'Wielrennen', 'ar': 'ركوب الدراجات', 'ru': 'Велоспорт', 'zh': '骑行', 'ja': 'サイクリング', 'ko': '사이클링',
  },
  'Volleyball': {
    'en': 'Volleyball', 'es': 'Voleibol', 'de': 'Volleyball', 'it': 'Pallavolo', 'pt': 'Voleibol', 'nl': 'Volleybal', 'ar': 'الكرة الطائرة', 'ru': 'Волейбол', 'zh': '排球', 'ja': 'バレーボール', 'ko': '배구',
  },
  'Rugby': {
    'en': 'Rugby', 'es': 'Rugby', 'de': 'Rugby', 'it': 'Rugby', 'pt': 'Râguebi', 'nl': 'Rugby', 'ar': 'الرغبي', 'ru': 'Регби', 'zh': '橄榄球', 'ja': 'ラグビー', 'ko': '럭비',
  },
  'Tennis de table': {
    'en': 'Table tennis', 'es': 'Tenis de mesa', 'de': 'Tischtennis', 'it': 'Tennistavolo', 'pt': 'Ténis de mesa', 'nl': 'Tafeltennis', 'ar': 'تنس الطاولة', 'ru': 'Настольный теннис', 'zh': '乒乓球', 'ja': '卓球', 'ko': '탁구',
  },
  'Escalade': {
    'en': 'Climbing', 'es': 'Escalada', 'de': 'Klettern', 'it': 'Arrampicata', 'pt': 'Escalada', 'nl': 'Klimmen', 'ar': 'التسلق', 'ru': 'Скалолазание', 'zh': '攀岩', 'ja': 'クライミング', 'ko': '클라이밍',
  },
  'Skateboard': {
    'en': 'Skateboarding', 'es': 'Skate', 'de': 'Skateboarden', 'it': 'Skateboard', 'pt': 'Skate', 'nl': 'Skateboarden', 'ar': 'التزلج على اللوح', 'ru': 'Скейтбординг', 'zh': '滑板', 'ja': 'スケボー', 'ko': '스케이트보드',
  },
  'Surf': {
    'en': 'Surfing', 'es': 'Surf', 'de': 'Surfen', 'it': 'Surf', 'pt': 'Surf', 'nl': 'Surfen', 'ar': 'ركوب الأمواج', 'ru': 'Сёрфинг', 'zh': '冲浪', 'ja': 'サーフィン', 'ko': '서핑',
  },
  'Ski': {
    'en': 'Skiing', 'es': 'Esquí', 'de': 'Skifahren', 'it': 'Sci', 'pt': 'Esqui', 'nl': 'Skiën', 'ar': 'التزلج', 'ru': 'Лыжи', 'zh': '滑雪', 'ja': 'スキー', 'ko': '스키',
  },
  'Badminton': {
    'en': 'Badminton', 'es': 'Bádminton', 'de': 'Badminton', 'it': 'Badminton', 'pt': 'Badminton', 'nl': 'Badminton', 'ar': 'الريشة الطائرة', 'ru': 'Бадминтон', 'zh': '羽毛球', 'ja': 'バドミントン', 'ko': '배드민턴',
  },
  'Romantique': {
    'en': 'Romantic', 'es': 'Romántico', 'de': 'Romantisch', 'it': 'Romantico', 'pt': 'Romântico', 'nl': 'Romantisch', 'ar': 'رومانسي', 'ru': 'Романтик', 'zh': '浪漫', 'ja': 'ロマンチック', 'ko': '로맨틱',
  },
  'Câlin': {
    'en': 'Cuddly', 'es': 'Cariñoso', 'de': 'Verschmust', 'it': 'Coccolone', 'pt': 'Carinhoso', 'nl': 'Knuffelig', 'ar': 'محب للعناق', 'ru': 'Обнимашки', 'zh': '爱抱抱', 'ja': '甘えん坊', 'ko': '포옹 좋아함',
  },
  'Chill': {
    'en': 'Chill', 'es': 'Tranqui', 'de': 'Chillig', 'it': 'Rilassato', 'pt': 'Descontraído', 'nl': 'Relaxed', 'ar': 'هادئ', 'ru': 'Расслабленный', 'zh': '随性', 'ja': 'まったり', 'ko': '느긋함',
  },
  'Fêtard': {
    'en': 'Party lover', 'es': 'Fiestero', 'de': 'Partymensch', 'it': 'Festaiolo', 'pt': 'Festeiro', 'nl': 'Feestbeest', 'ar': 'محب الحفلات', 'ru': 'Тусовщик', 'zh': '派对达人', 'ja': 'パーティー好き', 'ko': '파티러',
  },
  'Noctambule': {
    'en': 'Night owl', 'es': 'Noctámbulo', 'de': 'Nachteule', 'it': 'Nottambulo', 'pt': 'Noctívago', 'nl': 'Nachtbraker', 'ar': 'محب السهر', 'ru': 'Сова', 'zh': '夜猫子', 'ja': '夜型', 'ko': '올빼미형',
  },
  'Matinal': {
    'en': 'Early bird', 'es': 'Madrugador', 'de': 'Frühaufsteher', 'it': 'Mattiniero', 'pt': 'Madrugador', 'nl': 'Ochtendmens', 'ar': 'محب الصباح', 'ru': 'Жаворонок', 'zh': '早起党', 'ja': '朝型', 'ko': '아침형',
  },
  'Méditation': {
    'en': 'Meditation', 'es': 'Meditación', 'de': 'Meditation', 'it': 'Meditazione', 'pt': 'Meditação', 'nl': 'Meditatie', 'ar': 'التأمل', 'ru': 'Медитация', 'zh': '冥想', 'ja': '瞑想', 'ko': '명상',
  },
  'Self-care': {
    'en': 'Self-care', 'es': 'Autocuidado', 'de': 'Selbstfürsorge', 'it': 'Cura di sé', 'pt': 'Autocuidado', 'nl': 'Zelfzorg', 'ar': 'العناية بالنفس', 'ru': 'Забота о себе', 'zh': '自我关爱', 'ja': 'セルフケア', 'ko': '셀프케어',
  },
  'Glow up': {
    'en': 'Glow up', 'es': 'Glow up', 'de': 'Glow-up', 'it': 'Glow up', 'pt': 'Glow up', 'nl': 'Glow-up', 'ar': 'التألق', 'ru': 'Преображение', 'zh': '蜕变', 'ja': '垢抜け', 'ko': '글로우업',
  },
  'Makeup': {
    'en': 'Makeup', 'es': 'Maquillaje', 'de': 'Make-up', 'it': 'Trucco', 'pt': 'Maquiagem', 'nl': 'Make-up', 'ar': 'المكياج', 'ru': 'Макияж', 'zh': '化妆', 'ja': 'メイク', 'ko': '메이크업',
  },
  'Skincare': {
    'en': 'Skincare', 'es': 'Cuidado de la piel', 'de': 'Hautpflege', 'it': 'Cura della pelle', 'pt': 'Cuidados com a pele', 'nl': 'Huidverzorging', 'ar': 'العناية بالبشرة', 'ru': 'Уход за кожей', 'zh': '护肤', 'ja': 'スキンケア', 'ko': '스킨케어',
  },
  'Fashion': {
    'en': 'Fashion', 'es': 'Moda', 'de': 'Fashion', 'it': 'Moda', 'pt': 'Moda', 'nl': 'Fashion', 'ar': 'الأزياء', 'ru': 'Мода', 'zh': '时尚', 'ja': 'ファッション', 'ko': '패션',
  },
  'Sneakers': {
    'en': 'Sneakers', 'es': 'Zapatillas', 'de': 'Sneakers', 'it': 'Sneakers', 'pt': 'Ténis', 'nl': 'Sneakers', 'ar': 'الأحذية الرياضية', 'ru': 'Кроссовки', 'zh': '球鞋', 'ja': 'スニーカー', 'ko': '스니커즈',
  },
  'Photographie': {
    'en': 'Photography', 'es': 'Fotografía', 'de': 'Fotografie', 'it': 'Fotografia', 'pt': 'Fotografia', 'nl': 'Fotografie', 'ar': 'التصوير', 'ru': 'Фотография', 'zh': '摄影', 'ja': '写真', 'ko': '사진',
  },
  'Shopping': {
    'en': 'Shopping', 'es': 'Compras', 'de': 'Shopping', 'it': 'Shopping', 'pt': 'Compras', 'nl': 'Shoppen', 'ar': 'التسوق', 'ru': 'Шопинг', 'zh': '购物', 'ja': 'ショッピング', 'ko': '쇼핑',
  },
  'Casanier': {
    'en': 'Homebody', 'es': 'Casero', 'de': 'Stubenhocker', 'it': 'Pantofolaio', 'pt': 'Caseiro', 'nl': 'Huismus', 'ar': 'محب البيت', 'ru': 'Домосед', 'zh': '宅家', 'ja': 'インドア派', 'ko': '집순이/집돌이',
  },
  'Aventurier': {
    'en': 'Adventurer', 'es': 'Aventurero', 'de': 'Abenteurer', 'it': 'Avventuriero', 'pt': 'Aventureiro', 'nl': 'Avonturier', 'ar': 'مغامر', 'ru': 'Искатель приключений', 'zh': '冒险家', 'ja': '冒険好き', 'ko': '모험가',
  },
  'K-dramas': {
    'en': 'K-dramas', 'es': 'K-dramas', 'de': 'K-Dramas', 'it': 'K-drama', 'pt': 'K-dramas', 'nl': 'K-drama\'s', 'ar': 'دراما كورية', 'ru': 'Дорамы', 'zh': '韩剧', 'ja': '韓ドラ', 'ko': 'K-드라마',
  },
  'Films d’horreur': {
    'en': 'Horror movies', 'es': 'Cine de terror', 'de': 'Horrorfilme', 'it': 'Film horror', 'pt': 'Filmes de terror', 'nl': 'Horrorfilms', 'ar': 'أفلام الرعب', 'ru': 'Фильмы ужасов', 'zh': '恐怖片', 'ja': 'ホラー映画', 'ko': '공포 영화',
  },
  'Films romantiques': {
    'en': 'Romance movies', 'es': 'Cine romántico', 'de': 'Liebesfilme', 'it': 'Film romantici', 'pt': 'Filmes românticos', 'nl': 'Romantische films', 'ar': 'أفلام رومانسية', 'ru': 'Мелодрамы', 'zh': '爱情片', 'ja': '恋愛映画', 'ko': '로맨스 영화',
  },
  'Science-fiction': {
    'en': 'Sci-fi', 'es': 'Ciencia ficción', 'de': 'Science-Fiction', 'it': 'Fantascienza', 'pt': 'Ficção científica', 'nl': 'Sciencefiction', 'ar': 'الخيال العلمي', 'ru': 'Научная фантастика', 'zh': '科幻', 'ja': 'SF', 'ko': 'SF',
  },
  'Comédies': {
    'en': 'Comedies', 'es': 'Comedias', 'de': 'Komödien', 'it': 'Commedie', 'pt': 'Comédias', 'nl': 'Komedies', 'ar': 'الكوميديا', 'ru': 'Комедии', 'zh': '喜剧', 'ja': 'コメディ', 'ko': '코미디',
  },
  'Drames': {
    'en': 'Drama', 'es': 'Drama', 'de': 'Drama', 'it': 'Drammi', 'pt': 'Drama', 'nl': 'Drama', 'ar': 'الدراما', 'ru': 'Драмы', 'zh': '剧情片', 'ja': 'ドラマ', 'ko': '드라마',
  },
  'Fantasy': {
    'en': 'Fantasy', 'es': 'Fantasía', 'de': 'Fantasy', 'it': 'Fantasy', 'pt': 'Fantasia', 'nl': 'Fantasy', 'ar': 'الفانتازيا', 'ru': 'Фэнтези', 'zh': '奇幻', 'ja': 'ファンタジー', 'ko': '판타지',
  },
  'Thrillers': {
    'en': 'Thrillers', 'es': 'Thrillers', 'de': 'Thriller', 'it': 'Thriller', 'pt': 'Thrillers', 'nl': 'Thrillers', 'ar': 'أفلام الإثارة', 'ru': 'Триллеры', 'zh': '惊悚片', 'ja': 'スリラー', 'ko': '스릴러',
  },
  'Documentaires': {
    'en': 'Documentaries', 'es': 'Documentales', 'de': 'Dokus', 'it': 'Documentari', 'pt': 'Documentários', 'nl': 'Documentaires', 'ar': 'الوثائقيات', 'ru': 'Документалки', 'zh': '纪录片', 'ja': 'ドキュメンタリー', 'ko': '다큐멘터리',
  },
  'PC Gaming': {
    'en': 'PC gaming', 'es': 'Juegos de PC', 'de': 'PC-Gaming', 'it': 'Giochi per PC', 'pt': 'Jogos de PC', 'nl': 'PC-gaming', 'ar': 'ألعاب الحاسوب', 'ru': 'Игры на ПК', 'zh': 'PC游戏', 'ja': 'PCゲーム', 'ko': 'PC 게임',
  },
  'Jeux de course': {
    'en': 'Racing games', 'es': 'Juegos de carreras', 'de': 'Rennspiele', 'it': 'Giochi di corse', 'pt': 'Jogos de corrida', 'nl': 'Racegames', 'ar': 'ألعاب السباق', 'ru': 'Гонки', 'zh': '竞速游戏', 'ja': 'レースゲーム', 'ko': '레이싱 게임',
  },
  'Japon': {
    'en': 'Japan', 'es': 'Japón', 'de': 'Japan', 'it': 'Giappone', 'pt': 'Japão', 'nl': 'Japan', 'ar': 'اليابان', 'ru': 'Япония', 'zh': '日本', 'ja': '日本', 'ko': '일본',
  },
  'Corée du Sud': {
    'en': 'South Korea', 'es': 'Corea del Sur', 'de': 'Südkorea', 'it': 'Corea del Sud', 'pt': 'Coreia do Sul', 'nl': 'Zuid-Korea', 'ar': 'كوريا الجنوبية', 'ru': 'Южная Корея', 'zh': '韩国', 'ja': '韓国', 'ko': '대한민국',
  },
  'Brésil': {
    'en': 'Brazil', 'es': 'Brasil', 'de': 'Brasilien', 'it': 'Brasile', 'pt': 'Brasil', 'nl': 'Brazilië', 'ar': 'البرازيل', 'ru': 'Бразилия', 'zh': '巴西', 'ja': 'ブラジル', 'ko': '브라질',
  },
  'France': {
    'en': 'France', 'es': 'Francia', 'de': 'Frankreich', 'it': 'Francia', 'pt': 'França', 'nl': 'Frankrijk', 'ar': 'فرنسا', 'ru': 'Франция', 'zh': '法国', 'ja': 'フランス', 'ko': '프랑스',
  },
  'USA': {
    'en': 'USA', 'es': 'EE. UU.', 'de': 'USA', 'it': 'USA', 'pt': 'EUA', 'nl': 'VS', 'ar': 'الولايات المتحدة', 'ru': 'США', 'zh': '美国', 'ja': 'アメリカ', 'ko': '미국',
  },
  'Italie': {
    'en': 'Italy', 'es': 'Italia', 'de': 'Italien', 'it': 'Italia', 'pt': 'Itália', 'nl': 'Italië', 'ar': 'إيطاليا', 'ru': 'Италия', 'zh': '意大利', 'ja': 'イタリア', 'ko': '이탈리아',
  },
  'Espagne': {
    'en': 'Spain', 'es': 'España', 'de': 'Spanien', 'it': 'Spagna', 'pt': 'Espanha', 'nl': 'Spanje', 'ar': 'إسبانيا', 'ru': 'Испания', 'zh': '西班牙', 'ja': 'スペイン', 'ko': '스페인',
  },
  'Royaume-Uni': {
    'en': 'United Kingdom', 'es': 'Reino Unido', 'de': 'Großbritannien', 'it': 'Regno Unito', 'pt': 'Reino Unido', 'nl': 'Verenigd Koninkrijk', 'ar': 'المملكة المتحدة', 'ru': 'Великобритания', 'zh': '英国', 'ja': 'イギリス', 'ko': '영국',
  },
  'Thaïlande': {
    'en': 'Thailand', 'es': 'Tailandia', 'de': 'Thailand', 'it': 'Thailandia', 'pt': 'Tailândia', 'nl': 'Thailand', 'ar': 'تايلاند', 'ru': 'Таиланд', 'zh': '泰国', 'ja': 'タイ', 'ko': '태국',
  },
  'Mexique': {
    'en': 'Mexico', 'es': 'México', 'de': 'Mexiko', 'it': 'Messico', 'pt': 'México', 'nl': 'Mexico', 'ar': 'المكسيك', 'ru': 'Мексика', 'zh': '墨西哥', 'ja': 'メキシコ', 'ko': '멕시코',
  },
  'Îles tropicales': {
    'en': 'Tropical islands', 'es': 'Islas tropicales', 'de': 'Tropeninseln', 'it': 'Isole tropicali', 'pt': 'Ilhas tropicais', 'nl': 'Tropische eilanden', 'ar': 'الجزر الاستوائية', 'ru': 'Тропические острова', 'zh': '热带海岛', 'ja': '南の島', 'ko': '열대 섬',
  },
  'Plage': {
    'en': 'Beach', 'es': 'Playa', 'de': 'Strand', 'it': 'Spiaggia', 'pt': 'Praia', 'nl': 'Strand', 'ar': 'الشاطئ', 'ru': 'Пляж', 'zh': '海滩', 'ja': 'ビーチ', 'ko': '해변',
  },
  'Voyage solo': {
    'en': 'Solo travel', 'es': 'Viajar solo', 'de': 'Alleinreisen', 'it': 'Viaggiare da soli', 'pt': 'Viajar sozinho', 'nl': 'Solo reizen', 'ar': 'السفر منفردًا', 'ru': 'Соло-путешествия', 'zh': '独自旅行', 'ja': '一人旅', 'ko': '혼자 여행',
  },
  'Backpacking': {
    'en': 'Backpacking', 'es': 'Mochilero', 'de': 'Backpacking', 'it': 'Zaino in spalla', 'pt': 'Mochilão', 'nl': 'Backpacken', 'ar': 'السفر بحقيبة الظهر', 'ru': 'Бэкпекинг', 'zh': '背包旅行', 'ja': 'バックパック旅', 'ko': '배낭여행',
  },
  'City trips': {
    'en': 'City trips', 'es': 'Escapadas urbanas', 'de': 'Städtetrips', 'it': 'Weekend in città', 'pt': 'Escapadas citadinas', 'nl': 'Stedentrips', 'ar': 'رحلات المدن', 'ru': 'Поездки по городам', 'zh': '城市游', 'ja': '街歩き旅', 'ko': '도시 여행',
  },
  'Cultures étrangères': {
    'en': 'Foreign cultures', 'es': 'Culturas extranjeras', 'de': 'Fremde Kulturen', 'it': 'Culture straniere', 'pt': 'Culturas estrangeiras', 'nl': 'Vreemde culturen', 'ar': 'ثقافات أجنبية', 'ru': 'Другие культуры', 'zh': '异国文化', 'ja': '異文化', 'ko': '외국 문화',
  },
  'Pizza': {
    'en': 'Pizza', 'es': 'Pizza', 'de': 'Pizza', 'it': 'Pizza', 'pt': 'Pizza', 'nl': 'Pizza', 'ar': 'البيتزا', 'ru': 'Пицца', 'zh': '披萨', 'ja': 'ピザ', 'ko': '피자',
  },
  'Burgers': {
    'en': 'Burgers', 'es': 'Hamburguesas', 'de': 'Burger', 'it': 'Hamburger', 'pt': 'Hambúrgueres', 'nl': 'Burgers', 'ar': 'البرغر', 'ru': 'Бургеры', 'zh': '汉堡', 'ja': 'バーガー', 'ko': '버거',
  },
  'Amateur de café': {
    'en': 'Coffee lover', 'es': 'Cafetero', 'de': 'Kaffeeliebhaber', 'it': 'Amante del caffè', 'pt': 'Amante de café', 'nl': 'Koffieliefhebber', 'ar': 'عاشق القهوة', 'ru': 'Кофеман', 'zh': '咖啡控', 'ja': 'コーヒー好き', 'ko': '커피 애호가',
  },
  'Bubble Tea': {
    'en': 'Bubble tea', 'es': 'Té de burbujas', 'de': 'Bubble Tea', 'it': 'Bubble tea', 'pt': 'Bubble tea', 'nl': 'Bubble tea', 'ar': 'شاي الفقاعات', 'ru': 'Бабл-ти', 'zh': '珍珠奶茶', 'ja': 'タピオカ', 'ko': '버블티',
  },
  'Tacos': {
    'en': 'Tacos', 'es': 'Tacos', 'de': 'Tacos', 'it': 'Tacos', 'pt': 'Tacos', 'nl': 'Taco\'s', 'ar': 'التاكو', 'ru': 'Тако', 'zh': '塔可', 'ja': 'タコス', 'ko': '타코',
  },
  'Cuisine italienne': {
    'en': 'Italian food', 'es': 'Comida italiana', 'de': 'Italienische Küche', 'it': 'Cucina italiana', 'pt': 'Comida italiana', 'nl': 'Italiaanse keuken', 'ar': 'المطبخ الإيطالي', 'ru': 'Итальянская кухня', 'zh': '意大利菜', 'ja': 'イタリアン', 'ko': '이탈리아 음식',
  },
  'Cuisine japonaise': {
    'en': 'Japanese food', 'es': 'Comida japonesa', 'de': 'Japanische Küche', 'it': 'Cucina giapponese', 'pt': 'Comida japonesa', 'nl': 'Japanse keuken', 'ar': 'المطبخ الياباني', 'ru': 'Японская кухня', 'zh': '日本料理', 'ja': '和食', 'ko': '일식',
  },
  'Cocktails': {
    'en': 'Cocktails', 'es': 'Cócteles', 'de': 'Cocktails', 'it': 'Cocktail', 'pt': 'Cocktails', 'nl': 'Cocktails', 'ar': 'الكوكتيلات', 'ru': 'Коктейли', 'zh': '鸡尾酒', 'ja': 'カクテル', 'ko': '칵테일',
  },
  'Restaurants': {
    'en': 'Restaurants', 'es': 'Restaurantes', 'de': 'Restaurants', 'it': 'Ristoranti', 'pt': 'Restaurantes', 'nl': 'Restaurants', 'ar': 'المطاعم', 'ru': 'Рестораны', 'zh': '餐厅', 'ja': 'レストラン巡り', 'ko': '맛집',
  },
  'Cuisine saine': {
    'en': 'Healthy food', 'es': 'Comida sana', 'de': 'Gesundes Essen', 'it': 'Cibo sano', 'pt': 'Comida saudável', 'nl': 'Gezond eten', 'ar': 'الطعام الصحي', 'ru': 'Здоровая еда', 'zh': '健康饮食', 'ja': 'ヘルシーフード', 'ko': '건강식',
  },
  'Chocolat': {
    'en': 'Chocolate', 'es': 'Chocolate', 'de': 'Schokolade', 'it': 'Cioccolato', 'pt': 'Chocolate', 'nl': 'Chocolade', 'ar': 'الشوكولاتة', 'ru': 'Шоколад', 'zh': '巧克力', 'ja': 'チョコレート', 'ko': '초콜릿',
  },
  'Dessin': {
    'en': 'Drawing', 'es': 'Dibujo', 'de': 'Zeichnen', 'it': 'Disegno', 'pt': 'Desenho', 'nl': 'Tekenen', 'ar': 'الرسم', 'ru': 'Рисование', 'zh': '画画', 'ja': 'お絵描き', 'ko': '그림',
  },
  'Vidéo': {
    'en': 'Video', 'es': 'Vídeo', 'de': 'Video', 'it': 'Video', 'pt': 'Vídeo', 'nl': 'Video', 'ar': 'الفيديو', 'ru': 'Видео', 'zh': '视频', 'ja': '動画', 'ko': '영상',
  },
  'Écriture': {
    'en': 'Writing', 'es': 'Escritura', 'de': 'Schreiben', 'it': 'Scrittura', 'pt': 'Escrita', 'nl': 'Schrijven', 'ar': 'الكتابة', 'ru': 'Писательство', 'zh': '写作', 'ja': '執筆', 'ko': '글쓰기',
  },
  'Piano': {
    'en': 'Piano', 'es': 'Piano', 'de': 'Klavier', 'it': 'Pianoforte', 'pt': 'Piano', 'nl': 'Piano', 'ar': 'البيانو', 'ru': 'Пианино', 'zh': '钢琴', 'ja': 'ピアノ', 'ko': '피아노',
  },
  'Guitare': {
    'en': 'Guitar', 'es': 'Guitarra', 'de': 'Gitarre', 'it': 'Chitarra', 'pt': 'Guitarra', 'nl': 'Gitaar', 'ar': 'الغيتار', 'ru': 'Гитара', 'zh': '吉他', 'ja': 'ギター', 'ko': '기타',
  },
  'Chant': {
    'en': 'Singing', 'es': 'Canto', 'de': 'Singen', 'it': 'Canto', 'pt': 'Canto', 'nl': 'Zingen', 'ar': 'الغناء', 'ru': 'Пение', 'zh': '唱歌', 'ja': '歌うこと', 'ko': '노래',
  },
  'Danse': {
    'en': 'Dance', 'es': 'Baile', 'de': 'Tanzen', 'it': 'Danza', 'pt': 'Dança', 'nl': 'Dansen', 'ar': 'الرقص', 'ru': 'Танцы', 'zh': '舞蹈', 'ja': 'ダンス', 'ko': '댄스',
  },
  'DJ': {
    'en': 'DJ', 'es': 'DJ', 'de': 'DJ', 'it': 'DJ', 'pt': 'DJ', 'nl': 'DJ', 'ar': 'دي جي', 'ru': 'Диджеинг', 'zh': 'DJ', 'ja': 'DJ', 'ko': 'DJ',
  },
  'Mode & couture': {
    'en': 'Fashion & sewing', 'es': 'Moda y costura', 'de': 'Mode & Nähen', 'it': 'Moda e cucito', 'pt': 'Moda e costura', 'nl': 'Mode & naaien', 'ar': 'الأزياء والخياطة', 'ru': 'Мода и шитьё', 'zh': '时装与缝纫', 'ja': 'ファッション・裁縫', 'ko': '패션 & 재봉',
  },
  'Jardinage': {
    'en': 'Gardening', 'es': 'Jardinería', 'de': 'Gärtnern', 'it': 'Giardinaggio', 'pt': 'Jardinagem', 'nl': 'Tuinieren', 'ar': 'البستنة', 'ru': 'Садоводство', 'zh': '园艺', 'ja': 'ガーデニング', 'ko': '원예',
  },
  'Chiens': {
    'en': 'Dogs', 'es': 'Perros', 'de': 'Hunde', 'it': 'Cani', 'pt': 'Cães', 'nl': 'Honden', 'ar': 'الكلاب', 'ru': 'Собаки', 'zh': '狗', 'ja': '犬', 'ko': '강아지',
  },
  'Chats': {
    'en': 'Cats', 'es': 'Gatos', 'de': 'Katzen', 'it': 'Gatti', 'pt': 'Gatos', 'nl': 'Katten', 'ar': 'القطط', 'ru': 'Кошки', 'zh': '猫', 'ja': '猫', 'ko': '고양이',
  },
  'Lecture': {
    'en': 'Reading', 'es': 'Lectura', 'de': 'Lesen', 'it': 'Lettura', 'pt': 'Leitura', 'nl': 'Lezen', 'ar': 'القراءة', 'ru': 'Чтение', 'zh': '阅读', 'ja': '読書', 'ko': '독서',
  },
  'Psychologie': {
    'en': 'Psychology', 'es': 'Psicología', 'de': 'Psychologie', 'it': 'Psicologia', 'pt': 'Psicologia', 'nl': 'Psychologie', 'ar': 'علم النفس', 'ru': 'Психология', 'zh': '心理学', 'ja': '心理学', 'ko': '심리학',
  },
  'Intelligence artificielle': {
    'en': 'Artificial intelligence', 'es': 'Inteligencia artificial', 'de': 'Künstliche Intelligenz', 'it': 'Intelligenza artificiale', 'pt': 'Inteligência artificial', 'nl': 'Kunstmatige intelligentie', 'ar': 'الذكاء الاصطناعي', 'ru': 'Искусственный интеллект', 'zh': '人工智能', 'ja': 'AI', 'ko': '인공지능',
  },
  'Programmation': {
    'en': 'Programming', 'es': 'Programación', 'de': 'Programmieren', 'it': 'Programmazione', 'pt': 'Programação', 'nl': 'Programmeren', 'ar': 'البرمجة', 'ru': 'Программирование', 'zh': '编程', 'ja': 'プログラミング', 'ko': '프로그래밍',
  },
  'Marketing': {
    'en': 'Marketing', 'es': 'Marketing', 'de': 'Marketing', 'it': 'Marketing', 'pt': 'Marketing', 'nl': 'Marketing', 'ar': 'التسويق', 'ru': 'Маркетинг', 'zh': '营销', 'ja': 'マーケティング', 'ko': '마케팅',
  },
  'E-commerce': {
    'en': 'E-commerce', 'es': 'Comercio electrónico', 'de': 'E-Commerce', 'it': 'E-commerce', 'pt': 'Comércio eletrónico', 'nl': 'E-commerce', 'ar': 'التجارة الإلكترونية', 'ru': 'Электронная торговля', 'zh': '电商', 'ja': 'EC', 'ko': '이커머스',
  },
  'Crypto': {
    'en': 'Crypto', 'es': 'Cripto', 'de': 'Krypto', 'it': 'Cripto', 'pt': 'Cripto', 'nl': 'Crypto', 'ar': 'العملات المشفرة', 'ru': 'Крипта', 'zh': '加密货币', 'ja': '仮想通貨', 'ko': '암호화폐',
  },
  'Développement personnel': {
    'en': 'Self-improvement', 'es': 'Desarrollo personal', 'de': 'Persönlichkeitsentwicklung', 'it': 'Crescita personale', 'pt': 'Desenvolvimento pessoal', 'nl': 'Persoonlijke groei', 'ar': 'تطوير الذات', 'ru': 'Саморазвитие', 'zh': '个人成长', 'ja': '自己啓発', 'ko': '자기계발',
  },
  'Philosophie': {
    'en': 'Philosophy', 'es': 'Filosofía', 'de': 'Philosophie', 'it': 'Filosofia', 'pt': 'Filosofia', 'nl': 'Filosofie', 'ar': 'الفلسفة', 'ru': 'Философия', 'zh': '哲学', 'ja': '哲学', 'ko': '철학',
  },
  'Amapiano': {
    'en': 'Amapiano', 'es': 'Amapiano', 'de': 'Amapiano', 'it': 'Amapiano', 'pt': 'Amapiano', 'nl': 'Amapiano', 'ar': 'أمابيانو', 'ru': 'Амапиано', 'zh': '阿玛钢琴', 'ja': 'アマピアノ', 'ko': '아마피아노',
  },
  'Gospel': {
    'en': 'Gospel', 'es': 'Gospel', 'de': 'Gospel', 'it': 'Gospel', 'pt': 'Gospel', 'nl': 'Gospel', 'ar': 'غوسبل', 'ru': 'Госпел', 'zh': '福音音乐', 'ja': 'ゴスペル', 'ko': '가스펠',
  },
  'Hip-hop': {
    'en': 'Hip-hop', 'es': 'Hip-hop', 'de': 'Hip-hop', 'it': 'Hip-hop', 'pt': 'Hip-hop', 'nl': 'Hip-hop', 'ar': 'هيب هوب', 'ru': 'Хип-хоп', 'zh': '嘻哈', 'ja': 'ヒップホップ', 'ko': '힙합',
  },
  'House': {
    'en': 'House', 'es': 'House', 'de': 'House', 'it': 'House', 'pt': 'House', 'nl': 'House', 'ar': 'هاوس', 'ru': 'Хаус', 'zh': '浩室', 'ja': 'ハウス', 'ko': '하우스',
  },
  'Jazz': {
    'en': 'Jazz', 'es': 'Jazz', 'de': 'Jazz', 'it': 'Jazz', 'pt': 'Jazz', 'nl': 'Jazz', 'ar': 'جاز', 'ru': 'Джаз', 'zh': '爵士', 'ja': 'ジャズ', 'ko': '재즈',
  },
  'Reggaeton': {
    'en': 'Reggaeton', 'es': 'Reggaeton', 'de': 'Reggaeton', 'it': 'Reggaeton', 'pt': 'Reggaeton', 'nl': 'Reggaeton', 'ar': 'ريغيتون', 'ru': 'Реггетон', 'zh': '雷鬼顿', 'ja': 'レゲトン', 'ko': '레게톤',
  },
  'Soul': {
    'en': 'Soul', 'es': 'Soul', 'de': 'Soul', 'it': 'Soul', 'pt': 'Soul', 'nl': 'Soul', 'ar': 'سول', 'ru': 'Соул', 'zh': '灵魂乐', 'ja': 'ソウル', 'ko': '소울',
  },
  'EDM': {
    'en': 'EDM', 'es': 'EDM', 'de': 'EDM', 'it': 'EDM', 'pt': 'EDM', 'nl': 'EDM', 'ar': 'الموسيقى الإلكترونية', 'ru': 'Электронная музыка', 'zh': '电子舞曲', 'ja': 'EDM', 'ko': 'EDM',
  },
  'Disney': {
    'en': 'Disney', 'es': 'Disney', 'de': 'Disney', 'it': 'Disney', 'pt': 'Disney', 'nl': 'Disney', 'ar': 'ديزني', 'ru': 'Дисней', 'zh': '迪士尼', 'ja': 'ディズニー', 'ko': '디즈니',
  },
  'Marvel': {
    'en': 'Marvel', 'es': 'Marvel', 'de': 'Marvel', 'it': 'Marvel', 'pt': 'Marvel', 'nl': 'Marvel', 'ar': 'مارفل', 'ru': 'Марвел', 'zh': '漫威', 'ja': 'マーベル', 'ko': '마블',
  },
  'DC Comics': {
    'en': 'DC Comics', 'es': 'DC Comics', 'de': 'DC Comics', 'it': 'DC Comics', 'pt': 'DC Comics', 'nl': 'DC Comics', 'ar': 'دي سي كوميكس', 'ru': 'DC Comics', 'zh': 'DC漫画', 'ja': 'DCコミックス', 'ko': 'DC 코믹스',
  },
  'Harry Potter': {
    'en': 'Harry Potter', 'es': 'Harry Potter', 'de': 'Harry Potter', 'it': 'Harry Potter', 'pt': 'Harry Potter', 'nl': 'Harry Potter', 'ar': 'هاري بوتر', 'ru': 'Гарри Поттер', 'zh': '哈利·波特', 'ja': 'ハリー・ポッター', 'ko': '해리 포터',
  },
  'Netflix': {
    'en': 'Netflix', 'es': 'Netflix', 'de': 'Netflix', 'it': 'Netflix', 'pt': 'Netflix', 'nl': 'Netflix', 'ar': 'نتفليكس', 'ru': 'Нетфликс', 'zh': '网飞', 'ja': 'ネットフリックス', 'ko': '넷플릭스',
  },
  'Call of Duty': {
    'en': 'Call of Duty', 'es': 'Call of Duty', 'de': 'Call of Duty', 'it': 'Call of Duty', 'pt': 'Call of Duty', 'nl': 'Call of Duty', 'ar': 'كول أوف ديوتي', 'ru': 'Call of Duty', 'zh': '使命召唤', 'ja': 'コール オブ デューティ', 'ko': '콜 오브 듀티',
  },
  'Fortnite': {
    'en': 'Fortnite', 'es': 'Fortnite', 'de': 'Fortnite', 'it': 'Fortnite', 'pt': 'Fortnite', 'nl': 'Fortnite', 'ar': 'فورتنايت', 'ru': 'Фортнайт', 'zh': '堡垒之夜', 'ja': 'フォートナイト', 'ko': '포트나이트',
  },
  'Minecraft': {
    'en': 'Minecraft', 'es': 'Minecraft', 'de': 'Minecraft', 'it': 'Minecraft', 'pt': 'Minecraft', 'nl': 'Minecraft', 'ar': 'ماينكرافت', 'ru': 'Майнкрафт', 'zh': '我的世界', 'ja': 'マインクラフト', 'ko': '마인크래프트',
  },
  'League of Legends': {
    'en': 'League of Legends', 'es': 'League of Legends', 'de': 'League of Legends', 'it': 'League of Legends', 'pt': 'League of Legends', 'nl': 'League of Legends', 'ar': 'ليج أوف ليجيندز', 'ru': 'Лига легенд', 'zh': '英雄联盟', 'ja': 'リーグ・オブ・レジェンド', 'ko': '리그 오브 레전드',
  },
  'Genshin Impact': {
    'en': 'Genshin Impact', 'es': 'Genshin Impact', 'de': 'Genshin Impact', 'it': 'Genshin Impact', 'pt': 'Genshin Impact', 'nl': 'Genshin Impact', 'ar': 'غينشين إمباكت', 'ru': 'Genshin Impact', 'zh': '原神', 'ja': '原神', 'ko': '원신',
  },
  'Mortal Kombat': {
    'en': 'Mortal Kombat', 'es': 'Mortal Kombat', 'de': 'Mortal Kombat', 'it': 'Mortal Kombat', 'pt': 'Mortal Kombat', 'nl': 'Mortal Kombat', 'ar': 'مورتال كومبات', 'ru': 'Мортал Комбат', 'zh': '真人快打', 'ja': 'モータルコンバット', 'ko': '모탈 컴뱃',
  },
  'Roblox': {
    'en': 'Roblox', 'es': 'Roblox', 'de': 'Roblox', 'it': 'Roblox', 'pt': 'Roblox', 'nl': 'Roblox', 'ar': 'روبلوكس', 'ru': 'Роблокс', 'zh': '罗布乐思', 'ja': 'ロブロックス', 'ko': '로블록스',
  },
  'Valorant': {
    'en': 'Valorant', 'es': 'Valorant', 'de': 'Valorant', 'it': 'Valorant', 'pt': 'Valorant', 'nl': 'Valorant', 'ar': 'فالورانت', 'ru': 'Valorant', 'zh': '无畏契约', 'ja': 'ヴァロラント', 'ko': '발로란트',
  },
};

/// Localised display text for an interest [key] (a French category/tag label
/// from `interests.dart`). Returns the key itself for French and for any term
/// without a translation, so display always degrades to the stored French
/// label rather than throwing.
String interestLabel(String key) {
  final lang = AppStrings.currentBcp47.value;
  if (lang == 'fr') return key;
  return _kInterestI18n[key]?[lang.split(RegExp('[-_]')).first] ?? key;
}
