import Foundation

/// Words (English and Korean) that video requests use for styles, characters, actions,
/// places, light, weather, moods and camera work. Korean entries are stems: particles and
/// endings that follow them are handled by `Lexed`. One-syllable Korean nouns that are also
/// common other words (개 "dog/items", 새 "bird/new", 말 "horse/speech", 눈 "snow/eye") appear
/// only with a particle or in a compound.
public enum VideoVocabulary {
    public typealias Entries = [(key: String, words: [String])]

    public static let styles: Entries = [
        ("hd2D", ["hd 2 d", "hd 2d", "hd2d", "hd 2 5 d", "2 5 d", "2.5 d", "2.5d", "diorama", "tilt shift", "pixel art in 3 d",
                  "3 d pixel art", "3 d pixel", "에이치디 투디", "에이치디투디", "디오라마", "틸트 시프트", "틸트시프트"]),
        ("pixel2D", ["pixel art", "pixel", "pixels", "pixelated", "8 bit", "8bit", "16 bit", "16bit", "retro game", "retro", "sprite",
                     "chiptune style", "픽셀 아트", "픽셀아트", "픽셀", "도트", "8 비트", "8비트", "16 비트", "16비트", "레트로 게임", "레트로", "고전 게임"]),
        ("realistic", ["photorealistic", "photo realistic", "realistic", "realism", "real life", "lifelike", "life like", "cinematic",
                       "live action", "documentary", "real world", "true to life", "hyper realistic", "hyperrealistic",
                       "실사", "사실적", "리얼", "현실적", "실제 같은", "실제같은", "진짜 같은", "진짜같은", "시네마틱", "다큐", "다큐멘터리", "영화 같은", "영화같은"]),
        ("toon3D", ["3 d", "3d", "three d", "three dimensional", "cgi", "3 d animation", "3d animation", "3 d animated", "clay", "claymation",
                    "3 디", "3디", "쓰리디", "입체", "3차원", "삼차원", "3 차원", "클레이"]),
        ("flat2D", ["2 d", "2d", "two d", "flat", "cartoon", "cartoons", "anime", "vector", "drawing", "drawn", "hand drawn", "illustration",
                    "illustrated", "storybook", "paper cut", "2 디", "2디", "투디", "평면", "만화", "카툰", "애니풍", "일본 애니", "애니 스타일", "그림", "일러스트", "동화책", "손그림"]),
    ]

    /// Characters and things that can appear in a video. The key is what renderers draw.
    public static let actors: Entries = [
        ("cat", ["cat", "kitten", "kitty", "고양이", "냥이", "야옹이", "아기 고양이"]),
        ("dog", ["dog", "puppy", "doggy", "doggo", "강아지", "멍멍이", "댕댕이", "개가", "개를", "개는", "개와", "개랑", "개 한 마리", "진돗개", "푸들"]),
        ("bird", ["bird", "birdie", "sparrow", "parrot", "owl", "eagle", "seagull", "pigeon", "새가", "새를", "새들", "새 한 마리", "참새", "앵무새",
                  "부엉이", "올빼미", "독수리", "갈매기", "비둘기"]),
        ("fish", ["fish", "goldfish", "물고기", "금붕어", "열대어"]),
        ("whale", ["whale", "whales", "고래"]),
        ("dolphin", ["dolphin", "돌고래"]),
        ("shark", ["shark", "상어"]),
        ("rabbit", ["rabbit", "bunny", "hare", "토끼"]),
        ("fox", ["fox", "여우"]),
        ("bear", ["bear", "teddy bear", "곰이", "곰을", "곰은", "곰과", "곰 한 마리", "곰돌이", "북극곰", "곰 인형"]),
        ("penguin", ["penguin", "펭귄"]),
        ("frog", ["frog", "toad", "개구리"]),
        ("butterfly", ["butterfly", "butterflies", "나비"]),
        ("turtle", ["turtle", "tortoise", "거북이", "거북"]),
        ("horse", ["horse", "pony", "stallion", "조랑말", "백마", "흑마", "망아지"]),
        ("unicorn", ["unicorn", "유니콘"]),
        ("dinosaur", ["dinosaur", "t rex", "trex", "tyrannosaurus", "공룡", "티라노"]),
        ("dragon", ["dragon", "드래곤", "용이", "용을", "용은", "용과", "용 한 마리", "아기 용"]),
        ("slime", ["slime", "blob", "슬라임"]),
        ("monster", ["monster", "creature", "goblin", "몬스터", "괴물", "고블린"]),
        ("ghost", ["ghost", "spirit", "유령", "귀신", "고스트"]),
        ("robot", ["robot", "android", "mech", "droid", "로봇", "안드로이드"]),
        ("astronaut", ["astronaut", "spaceman", "cosmonaut", "우주비행사", "우주 비행사", "우주인"]),
        ("knight", ["knight", "hero", "warrior", "swordsman", "adventurer", "기사", "용사", "전사", "검사", "모험가", "주인공"]),
        ("wizard", ["wizard", "witch", "mage", "sorcerer", "마법사", "마녀"]),
        ("princess", ["princess", "queen", "prince", "king", "공주", "왕자", "여왕", "임금", "왕이"]),
        ("ninja", ["ninja", "samurai", "닌자", "사무라이"]),
        ("girl", ["girl", "woman", "lady", "소녀", "여자", "여자아이", "아가씨"]),
        ("boy", ["boy", "man", "guy", "kid", "child", "person", "someone", "소년", "남자", "남자아이", "아이가", "아이를", "아이는", "사람", "어린이"]),
        ("people", ["people", "crowd", "friends", "family", "children", "kids", "사람들", "친구들", "가족", "아이들", "군중"]),
        ("car", ["car", "race car", "racecar", "sports car", "supercar", "taxi", "자동차", "경주용 차", "경주차", "스포츠카", "레이싱카", "택시",
                 "차를", "차는", "차 한 대", "자동차들"]),
        ("truck", ["truck", "lorry", "fire truck", "fire engine", "트럭", "소방차"]),
        ("bus", ["bus", "버스"]),
        ("train", ["train", "locomotive", "steam train", "subway", "기차", "열차", "증기기관차", "지하철", "고속열차"]),
        ("bicycle", ["bicycle", "bike", "cyclist", "자전거"]),
        ("motorcycle", ["motorcycle", "motorbike", "scooter", "오토바이", "스쿠터"]),
        ("airplane", ["airplane", "aeroplane", "plane", "jet", "airliner", "jet plane", "비행기", "제트기", "여객기", "전투기"]),
        ("helicopter", ["helicopter", "chopper", "헬리콥터", "헬기"]),
        ("rocket", ["rocket", "space rocket", "missile", "로켓", "우주 로켓"]),
        ("spaceship", ["spaceship", "space ship", "starship", "spacecraft", "space shuttle", "shuttle", "ufo", "flying saucer",
                       "우주선", "우주왕복선", "비행접시", "유에프오"]),
        ("boat", ["boat", "ship", "sailboat", "yacht", "pirate ship", "canoe", "보트", "요트", "범선", "해적선", "선박", "배를", "배 한 척", "돛단배"]),
        ("submarine", ["submarine", "잠수함"]),
        ("balloon", ["hot air balloon", "balloon", "balloons", "열기구", "풍선"]),
        ("ball", ["ball", "beach ball", "soccer ball", "football", "basketball", "공", "공을", "공이", "공은", "공과", "공 하나", "축구공", "농구공", "비치볼"]),
        ("kite", ["kite", "연을", "연날리기", "방패연", "가오리연"]),
        ("star", ["shooting star", "falling star", "star", "별똥별", "유성"]),
        ("planet", ["planet", "earth", "the moon", "mars", "saturn", "jupiter", "행성", "지구", "토성", "목성", "화성이", "화성을"]),
        ("flower", ["flower", "flowers", "rose", "sunflower", "tulip", "꽃", "장미", "해바라기", "튤립", "꽃들"]),
        ("tree", ["tree", "trees", "나무가", "나무를", "나무들", "나무 한 그루", "소나무", "벚나무"]),
        ("house", ["house", "cottage", "cabin", "home", "집이", "집을", "오두막", "통나무집"]),
        ("castle", ["castle", "palace", "fortress", "성이", "성을", "성곽", "궁전", "요새"]),
    ]

    /// What the characters do.
    public static let actions: Entries = [
        ("chase", ["chasing", "chase", "chases", "chased", "running after", "runs after", "run after", "pursue", "pursuing", "pursues",
                   "쫓", "쫓아", "쫓는", "쫓아가", "뒤쫓", "따라가는", "따라다니"]),
        ("race", ["racing", "race", "races", "경주", "레이스", "시합", "달리기 시합"]),
        ("launch", ["launching", "launch", "launches", "lift off", "liftoff", "lifting off", "blast off", "blasting off", "takes off", "taking off",
                    "take off", "발사", "이륙", "솟아오르"]),
        ("land", ["landing", "lands", "touch down", "touching down", "착륙"]),
        ("orbit", ["orbiting", "orbit", "orbits", "circling", "circle around", "revolving", "공전", "궤도", "주위를 도"]),
        ("fly", ["flying", "fly", "flies", "soaring", "soar", "soars", "gliding", "glide", "날아", "날아가", "날아다니", "날고", "비행하",
                 "하늘을 나"]),
        ("swim", ["swimming", "swim", "swims", "diving", "dive", "헤엄", "수영", "잠수"]),
        ("drive", ["driving", "drive", "drives", "cruising", "cruise", "운전", "주행", "질주"]),
        ("sail", ["sailing", "sail", "sails", "항해"]),
        ("run", ["running", "run", "runs", "sprinting", "sprint", "dashing", "dash", "jogging", "jog", "달리", "달려", "뛰어가", "뛰는", "뛰어다니",
                 "달린다", "질주하"]),
        ("walk", ["walking", "walk", "walks", "strolling", "stroll", "wandering", "wander", "걷", "걷는", "걷고", "걸어", "걸어가", "산책", "거닐"]),
        ("jump", ["jumping", "jump", "jumps", "hopping", "hop", "hops", "leaping", "leap", "bouncing", "bounce", "bounces", "점프", "뛰어오르",
                  "깡충", "통통 튀", "튀어 오르", "튀는"]),
        ("dance", ["dancing", "dance", "dances", "grooving", "춤", "춤추", "댄스"]),
        ("fight", ["fighting", "fight", "fights", "battle", "battling", "duel", "attack", "attacking", "싸우", "싸움", "전투", "결투", "공격"]),
        ("explode", ["exploding", "explode", "explodes", "explosion", "blowing up", "blow up", "fireworks", "firework", "폭발", "터지", "터뜨",
                     "불꽃놀이", "불꽃 놀이"]),
        ("spin", ["spinning", "spin", "spins", "rotating", "rotate", "twirling", "twirl", "회전", "빙글빙글", "빙빙"]),
        ("float", ["floating", "float", "floats", "drifting", "drift", "hovering", "hover", "떠다니", "둥둥", "떠오르", "떠 있"]),
        ("sleep", ["sleeping", "sleep", "sleeps", "napping", "nap", "자는", "잠자", "잠든", "낮잠"]),
        ("eat", ["eating", "eat", "eats", "munching", "먹", "먹는", "먹고"]),
        ("play", ["playing", "play", "plays", "놀", "노는", "놀고", "놀이"]),
        ("wave", ["waving", "wave", "waves hello", "greeting", "say hello", "says hello", "손을 흔들", "손 흔드", "인사"]),
        ("grow", ["growing", "grow", "grows", "blooming", "bloom", "blossoming", "sprouting", "자라", "피어나", "피어", "싹"]),
        ("explore", ["exploring", "explore", "explores", "adventure", "journey", "quest", "traveling", "travelling", "탐험", "모험", "여행", "원정"]),
        ("fall", ["falling", "fall", "falls", "떨어지", "추락"]),
    ]

    /// Where it happens.
    public static let settings: Entries = [
        ("space", ["outer space", "space", "galaxy", "universe", "the stars", "nebula", "우주", "은하", "은하수", "성운"]),
        ("moon", ["on the moon", "lunar", "moon surface", "달에서", "달 위", "달 표면", "월면"]),
        ("mars", ["on mars", "mars surface", "red planet", "화성에서", "화성 표면"]),
        ("underwater", ["underwater", "under water", "under the sea", "coral reef", "seabed", "ocean floor", "deep sea", "바닷속", "바다 속", "수중",
                        "물속", "물 속", "산호초", "심해", "해저"]),
        ("beach", ["beach", "seaside", "shore", "coast", "island", "tropical", "해변", "바닷가", "해안", "섬", "모래사장", "백사장", "열대"]),
        ("ocean", ["ocean", "sea", "open sea", "waves", "바다", "대양", "파도"]),
        ("lake", ["lake", "river", "pond", "stream", "호수", "강가", "강에서", "강 위", "연못", "시냇가", "냇가"]),
        ("forest", ["forest", "woods", "woodland", "jungle", "rainforest", "숲", "숲속", "숲 속", "정글", "밀림", "산림"]),
        ("mountains", ["mountains", "mountain", "hills", "valley", "cliff", "peak", "alps", "산맥", "산에서", "산 위", "산속", "산을", "계곡", "절벽",
                       "봉우리", "언덕"]),
        ("desert", ["desert", "dunes", "sand dunes", "sahara", "사막", "모래 언덕"]),
        ("snow", ["winter", "snowfield", "snowy field", "arctic", "antarctica", "glacier", "tundra", "north pole", "겨울", "설원", "눈밭", "북극", "남극",
                  "빙하", "눈 덮인"]),
        ("city", ["city", "downtown", "skyline", "metropolis", "street", "streets", "skyscrapers", "neon city", "cyberpunk city", "도시", "시내",
                  "거리", "빌딩", "도심", "번화가", "고층 빌딩"]),
        ("village", ["village", "town", "town square", "마을", "시골 마을", "동네"]),
        ("castle", ["kingdom", "castle grounds", "palace garden", "왕국", "성 앞", "성 안", "성에서"]),
        ("dungeon", ["dungeon", "cave", "cavern", "mine", "underground", "던전", "동굴", "지하", "광산"]),
        ("volcano", ["volcano", "lava", "magma", "화산", "용암"]),
        ("sky", ["the sky", "sky", "clouds", "above the clouds", "skies", "하늘", "구름 위", "창공"]),
        ("road", ["road", "highway", "race track", "racetrack", "track", "motorway", "도로", "고속도로", "경주장", "트랙", "서킷"]),
        ("room", ["room", "bedroom", "living room", "kitchen", "indoors", "inside the house", "방에서", "방 안", "거실", "부엌", "침실", "실내", "집 안"]),
        ("meadow", ["meadow", "field", "fields", "park", "grassland", "garden", "countryside", "farm", "lawn", "초원", "들판", "공원", "잔디", "정원",
                    "시골", "농장", "풀밭", "꽃밭"]),
    ]

    public static let times: Entries = [
        ("morning", ["sunrise", "dawn", "morning", "early morning", "daybreak", "아침", "새벽", "일출", "해돋이", "해 뜨는"]),
        ("sunset", ["sunset", "dusk", "evening", "golden hour", "twilight", "sundown", "노을", "해질녘", "해 질 녘", "석양", "저녁", "황혼", "일몰",
                    "해 지는"]),
        ("night", ["night", "midnight", "nighttime", "night time", "moonlight", "moonlit", "starry", "at night", "밤", "한밤", "야경", "달빛", "별빛",
                   "밤하늘", "깜깜한"]),
        ("day", ["daytime", "day time", "noon", "midday", "afternoon", "sunny", "bright day", "낮", "정오", "오후", "한낮", "화창한", "맑은 날"]),
    ]

    public static let weathers: Entries = [
        ("storm", ["storm", "stormy", "thunderstorm", "thunder", "lightning", "hurricane", "typhoon", "폭풍", "폭풍우", "천둥", "번개", "태풍", "뇌우"]),
        ("rain", ["rain", "rainy", "raining", "drizzle", "downpour", "showers", "비가", "비를", "비 오는", "비오는", "비 내리는", "비 오게", "비가 오게", "비 내리게", "비가 내리게", "비 와", "소나기", "장마",
                  "빗속", "빗방울"]),
        ("snow", ["snowing", "snowy", "snowfall", "snowflakes", "blizzard", "snow", "눈이 오는", "눈 오는", "눈오는", "눈 내리는", "눈이 내리는", "눈 오게", "눈이 오게", "눈 내리게", "눈이 내리게",
                  "눈보라", "함박눈", "눈송이"]),
        ("fog", ["fog", "foggy", "mist", "misty", "haze", "hazy", "안개", "자욱한"]),
        ("cloudy", ["cloudy", "overcast", "gloomy", "흐린", "구름 낀", "구름이 많은", "잔뜩 흐린"]),
        ("clear", ["clear sky", "clear skies", "clear weather", "맑은", "쾌청"]),
    ]

    public static let moods: Entries = [
        ("epic", ["epic", "heroic", "dramatic", "intense", "grand", "majestic", "action packed", "action", "powerful", "웅장한", "장엄한", "박진감",
                  "극적인", "영웅적", "강렬한", "액션"]),
        ("mysterious", ["mysterious", "magical", "fantasy", "dreamy", "enchanted", "mystical", "ethereal", "신비로운", "신비한", "마법", "환상적인",
                        "판타지", "몽환적", "몽환"]),
        ("scary", ["scary", "spooky", "horror", "creepy", "eerie", "haunted", "frightening", "무서운", "공포", "으스스", "오싹", "섬뜩"]),
        ("sad", ["sad", "melancholy", "melancholic", "lonely", "emotional", "tearful", "bittersweet", "슬픈", "쓸쓸", "우울", "감성적", "애잔", "눈물"]),
        ("romantic", ["romantic", "love", "lovely", "sweet", "로맨틱", "사랑", "달콤"]),
        ("calm", ["calm", "peaceful", "relaxing", "relaxed", "serene", "chill", "cozy", "cosy", "gentle", "quiet", "tranquil", "평화로운", "잔잔한",
                  "편안한", "고요한", "차분한", "아늑한", "힐링", "여유로운"]),
        ("funny", ["funny", "silly", "comedy", "comic", "hilarious", "goofy", "웃긴", "코믹", "익살", "우스꽝"]),
        ("energetic", ["energetic", "exciting", "upbeat", "lively", "dynamic", "fast paced", "hype", "활기찬", "역동적", "신나는", "경쾌한", "흥겨운"]),
        ("happy", ["happy", "cheerful", "joyful", "fun", "bright", "playful", "cute", "adorable", "행복한", "즐거운", "밝은", "유쾌한", "귀여운",
                   "사랑스러운", "명랑"]),
    ]

    public static let cameras: Entries = [
        ("orbit", ["orbiting camera", "orbit shot", "360", "360 degree", "turntable", "rotating camera", "camera circles", "circling camera",
                   "360 도", "빙 둘러", "한 바퀴 돌며", "회전하는 카메라"]),
        ("flyover", ["drone shot", "drone", "aerial", "aerial shot", "flyover", "fly over", "bird's eye", "birds eye", "from above", "top down",
                     "드론", "항공", "항공 촬영", "하늘에서 내려다", "위에서 내려다", "부감"]),
        ("follow", ["tracking shot", "follow shot", "following", "follow cam", "tracking", "camera follows", "따라가며", "따라가는 카메라", "추적",
                    "트래킹"]),
        ("dollyIn", ["zoom in", "zooming in", "push in", "dolly in", "close up", "closeup", "close-up", "줌인", "줌 인", "확대", "다가가", "클로즈업"]),
        ("dollyOut", ["zoom out", "zooming out", "pull back", "pulling back", "dolly out", "reveal", "줌아웃", "줌 아웃", "멀어지", "축소"]),
        ("pan", ["pan", "panning", "pans", "sweeping", "패닝", "훑어"]),
        ("crane", ["crane shot", "crane", "rising camera", "camera rises", "크레인", "솟아오르는 카메라"]),
        ("shake", ["shaky", "handheld", "hand held", "camera shake", "흔들리는", "핸드헬드"]),
        ("still", ["static camera", "still camera", "fixed camera", "locked off", "static shot", "고정 카메라", "고정된 카메라", "카메라 고정"]),
    ]

    public static let genres: Entries = [
        ("chiptune", ["chiptune", "8 bit music", "game music", "retro music", "칩튠", "8비트 음악", "게임 음악", "레트로 음악"]),
        ("orchestral", ["orchestral", "orchestra", "symphonic", "symphony", "epic music", "cinematic music", "film score", "오케스트라", "교향",
                        "웅장한 음악", "영화 음악"]),
        ("piano", ["piano", "피아노"]),
        ("electronic", ["electronic", "edm", "synth", "synthwave", "techno", "house music", "전자음악", "전자 음악", "일렉", "신스", "테크노"]),
        ("rock", ["rock music", "rock song", "guitar riff", "metal music", "락 음악", "록 음악", "락음악", "록음악", "메탈"]),
        ("lofi", ["lofi", "lo fi", "chillhop", "로파이"]),
        ("jazz", ["jazz", "swing", "재즈", "스윙"]),
        ("acoustic", ["acoustic", "guitar", "folk", "어쿠스틱", "통기타", "기타 연주", "포크"]),
    ]

    /// Particles and parallel subjects for the "who chases whom" roles (Korean object marking).
    public static let koreanObjectEndings: [String] = ["을", "를"]

    // MARK: Phrases detected on the raw text

    public static let portraitWords = ["vertical", "portrait", "shorts", "short form", "reels", "reel", "tiktok", "tik tok", "story format",
                                "phone screen", "세로", "쇼츠", "숏츠", "릴스", "틱톡", "숏폼", "세로형"]
    public static let squareWords = ["square", "instagram post", "정사각형", "정방형", "1 대 1"]
    public static let landscapeWords = ["landscape", "horizontal", "widescreen", "wide screen", "youtube", "가로", "가로형", "와이드"]

    public static let fullHDWords = ["1080 p", "1080", "full hd", "fullhd", "fhd", "high quality", "high resolution", "hi res", "hq", "고화질", "고해상도",
                              "풀hd", "풀 hd", "풀에이치디", "선명하게"]
    public static let uhdWords = ["4 k", "uhd", "ultra hd", "2160 p", "2160", "4 케이", "초고화질"]
    public static let lowWords = ["480 p", "480", "low quality", "low resolution", "small file", "quick preview", "저화질", "저해상도", "미리보기", "빠르게 대충"]

    public static let narrationWords = ["narration", "narrated", "narrate", "narrator", "voice over", "voiceover", "voice-over", "with a voice", "explain",
                                 "explaining", "explains", "tell the story", "tells the story", "storytelling", "describe it", "내레이션", "나레이션",
                                 "해설", "설명해", "설명하는", "설명과", "목소리로", "더빙", "읽어 주는", "읽어주는", "이야기해 주는", "들려주는"]
    public static let captionWords = ["subtitles", "subtitle", "captions", "caption", "with text", "on screen text", "자막", "캡션"]
    public static let noMusicWords = ["no music", "without music", "without any music", "no background music", "music off", "mute the music", "silent",
                               "음악 없이", "음악없이", "음악은 빼", "음악 빼", "배경음악 없이", "배경음악 빼", "브금 없이", "무음", "소리 없이", "조용하게"]
    public static let noEffectsWords = ["no sound effects", "without sound effects", "no sfx", "no effects", "silent", "효과음 없이", "효과음 빼", "무음",
                                 "소리 없이"]
    public static let slowWords = ["slow motion", "slowmo", "slow mo", "slowly", "slow", "leisurely", "슬로우 모션", "슬로모션", "슬로우", "천천히",
                            "느리게", "느릿느릿", "느린"]
    public static let fastWords = ["time lapse", "timelapse", "fast forward", "quickly", "fast", "speedy", "rapid", "타임랩스", "빠르게", "빨리", "빠른",
                            "고속"]
    public static let storyWords = ["story", "stories", "tale", "fairy tale", "fable", "episode", "short film", "movie", "film", "plot", "saga",
                             "이야기", "동화", "스토리", "단편", "영화", "줄거리", "에피소드", "사연"]
    public static let cinematicFPSWords = ["cinematic", "film look", "24 fps", "movie look", "시네마틱", "영화처럼", "영화 같은", "영화같은"]
    public static let smoothFPSWords = ["60 fps", "60 frames", "silky smooth", "smooth motion", "60 프레임", "부드럽게", "부드러운"]
    public static let internetWords = ["real footage", "real video", "real photos", "real pictures", "actual footage", "stock footage", "archive footage",
                                "archival", "from the internet", "from the web", "online footage", "news footage", "photos of", "실제 영상",
                                "실제 사진", "실제 장면", "자료 화면", "자료화면", "인터넷에서", "웹에서", "기록 영상", "실제 모습"]
    public static let generatedWords = ["ai image", "ai images", "ai generated", "generated images", "image generation", "illustrated scenes",
                                 "이미지 생성", "그림 생성", "ai 그림", "생성한 그림"]
    public static let longerWords = ["longer", "extend", "more time", "더 길게", "길게", "늘려"]
    public static let shorterWords = ["shorter", "trim", "cut it down", "더 짧게", "짧게", "줄여"]
    public static let anotherWords = ["another version", "different version", "new version", "try again", "another one", "different one",
                               "다른 버전", "새 버전", "다시 만들어", "다른 걸로", "하나 더"]

    /// Words that make a request a video request in the first place.
    public static let videoWords = ["video", "videos", "clip", "animation", "animated", "movie", "film", "short film", "cartoon", "footage", "trailer",
                             "music video", "timelapse", "time lapse", "slideshow", "slide show", "gif",
                             "영상", "동영상", "비디오", "애니메이션", "애니", "클립", "영화", "만화 영상", "뮤직비디오", "뮤비", "짤", "움짤", "숏폼",
                             "쇼츠", "릴스", "슬라이드쇼"]
    public static let makeWords = ["make", "create", "generate", "render", "produce", "animate", "build", "draw", "show me", "give me", "film",
                            "만들", "생성", "제작", "그려", "보여", "렌더", "찍어", "뽑아"]

    // MARK: Lookups

    /// English name of a key, as used in English titles and narration.
    public static let englishNames: [String: String] = [
        "cat": "cat", "dog": "dog", "bird": "bird", "fish": "fish", "whale": "whale", "dolphin": "dolphin", "shark": "shark", "rabbit": "rabbit",
        "fox": "fox", "bear": "bear", "penguin": "penguin", "frog": "frog", "butterfly": "butterfly", "turtle": "turtle", "horse": "horse",
        "unicorn": "unicorn", "dinosaur": "dinosaur", "dragon": "dragon", "slime": "slime", "monster": "monster", "ghost": "ghost",
        "robot": "robot", "astronaut": "astronaut", "knight": "knight", "wizard": "wizard", "princess": "princess", "ninja": "ninja",
        "girl": "girl", "boy": "boy", "people": "friends", "car": "car", "truck": "truck", "bus": "bus", "train": "train", "bicycle": "bicycle",
        "motorcycle": "motorcycle", "airplane": "airplane", "helicopter": "helicopter", "rocket": "rocket", "spaceship": "spaceship",
        "boat": "boat", "submarine": "submarine", "balloon": "balloon", "ball": "ball", "kite": "kite", "star": "shooting star",
        "planet": "planet", "flower": "flower", "tree": "tree", "house": "house", "castle": "castle",
        "space": "space", "moon": "the moon", "mars": "Mars", "underwater": "the deep sea", "beach": "the beach", "ocean": "the ocean",
        "lake": "the lake", "forest": "the forest", "mountains": "the mountains", "desert": "the desert", "snow": "the snowy north",
        "city": "the city", "village": "the village", "dungeon": "the cave", "volcano": "the volcano", "sky": "the sky", "road": "the open road",
        "room": "the room", "meadow": "the meadow",
    ]

    public static let koreanNames: [String: String] = [
        "cat": "고양이", "dog": "강아지", "bird": "새", "fish": "물고기", "whale": "고래", "dolphin": "돌고래", "shark": "상어", "rabbit": "토끼",
        "fox": "여우", "bear": "곰", "penguin": "펭귄", "frog": "개구리", "butterfly": "나비", "turtle": "거북이", "horse": "말",
        "unicorn": "유니콘", "dinosaur": "공룡", "dragon": "용", "slime": "슬라임", "monster": "몬스터", "ghost": "유령",
        "robot": "로봇", "astronaut": "우주비행사", "knight": "기사", "wizard": "마법사", "princess": "공주", "ninja": "닌자",
        "girl": "소녀", "boy": "소년", "people": "친구들", "car": "자동차", "truck": "트럭", "bus": "버스", "train": "기차", "bicycle": "자전거",
        "motorcycle": "오토바이", "airplane": "비행기", "helicopter": "헬리콥터", "rocket": "로켓", "spaceship": "우주선",
        "boat": "배", "submarine": "잠수함", "balloon": "열기구", "ball": "공", "kite": "연", "star": "별똥별",
        "planet": "행성", "flower": "꽃", "tree": "나무", "house": "집", "castle": "성",
        "space": "우주", "moon": "달", "mars": "화성", "underwater": "깊은 바닷속", "beach": "해변", "ocean": "바다",
        "lake": "호숫가", "forest": "숲", "mountains": "산", "desert": "사막", "snow": "눈 덮인 설원",
        "city": "도시", "village": "마을", "dungeon": "동굴", "volcano": "화산", "sky": "하늘", "road": "도로",
        "room": "방", "meadow": "초원",
    ]

    /// Kinds that move through the air, water or on wheels (their natural way of moving).
    public static let flyers: Set<String> = ["bird", "butterfly", "dragon", "airplane", "helicopter", "rocket", "spaceship", "balloon", "kite", "star",
                                      "ghost", "unicorn"]
    public static let swimmers: Set<String> = ["fish", "whale", "dolphin", "shark", "submarine", "turtle"]
    public static let vehicles: Set<String> = ["car", "truck", "bus", "train", "bicycle", "motorcycle", "airplane", "helicopter", "rocket", "spaceship",
                                        "boat", "submarine", "balloon"]
    public static let props: Set<String> = ["ball", "kite", "star", "planet", "flower", "tree", "house", "castle", "balloon"]
    public static let fantasy: Set<String> = ["dragon", "slime", "monster", "ghost", "knight", "wizard", "princess", "unicorn", "ninja"]
    public static let animals: Set<String> = ["cat", "dog", "bird", "fish", "whale", "dolphin", "shark", "rabbit", "fox", "bear", "penguin", "frog",
                                       "butterfly", "turtle", "horse", "unicorn", "dinosaur", "dragon"]
    public static let humans: Set<String> = ["astronaut", "knight", "wizard", "princess", "ninja", "girl", "boy", "people"]
}
