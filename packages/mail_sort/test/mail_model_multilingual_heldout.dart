// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// Hand-written, made-up emails in the languages the synthetic training
/// mail barely has (Chinese, Simplified and Traditional, Japanese,
/// Spanish, Malay) and two it has (French, German): one of each kind per
/// language, plus two hard negatives each (travel deals and tours that
/// read like bookings). For the embedding spike's evaluation
/// (docs/embedding-spike.md); nothing trains on it. Every company,
/// person, code and amount is invented. Nobody's real mail.
library;

import 'package:mail_sort/mail_sort.dart';

import 'mail_model_heldout.dart';

const _s = MailKind.subscription;
const _d = MailKind.delivery;
const _b = MailKind.booking;
const _a = MailKind.account;
const _p = MailKind.appointment;

/// The emails, by language: `zh-Hans`, `zh-Hant`, `ja`, `es`, `ms`,
/// `fr`, `de`.
final multilingualHeldOut = <String, List<Labelled>>{
  'zh-Hans': [
    Labelled(
      _b,
      'service@fly-dongfang.example.cn',
      '东方蓝天航空',
      '您的电子客票行程单 - 订单号 E8K2QX',
      '尊敬的王先生，您的机票已出票。\n航班 DF5137 上海浦东 PVG → 成都天府 TFU\n'
          '2026年12月18日 08:35 起飞 11:50 到达\n票号 781-2398412233\n'
          '座位 32K 经济舱\n请提前两小时到达机场办理值机。',
      type: BookingType.flight,
    ),
    Labelled(
      _b,
      'noreply@rail-ticket.example.cn',
      '铁路购票',
      '购票成功通知',
      '您已成功购买 12月20日 G1375 次列车车票，北京南站 07:00 开，'
          '上海虹桥站 11:28 到。\n二等座 05车 12F号，票价 ¥553.0。\n'
          '取票号 E492837561，请携带有效身份证件乘车。',
      type: BookingType.train,
    ),
    Labelled(
      _b,
      'booking@huazhu-stay.example.cn',
      '悦居酒店',
      '预订确认：杭州西湖店 12月24日入住',
      '您的预订已确认。\n入住 2026-12-24 14:00 后，离店 2026-12-26 12:00 前\n'
          '高级大床房 1间 2晚，含双早\n订单号 HZ20261224-8812\n'
          '到店支付 ¥1,236',
      type: BookingType.stay,
    ),
    Labelled(
      _b,
      'tickets@damai-live.example.cn',
      '大麦演出',
      '订票成功：城市之光巡回演唱会',
      '您购买的演出门票已出票。\n演出时间：2027年1月9日 19:30\n'
          '场馆：深圳湾体育中心 内场 B区 7排 15座\n电子票已放入"我的票夹"，'
          '入场时请出示二维码。订单 DM7734920',
      type: BookingType.event,
    ),
    Labelled(
      _b,
      'noreply@dianping-table.example.cn',
      '订座助手',
      '餐厅订座成功：老灶台川菜 周六 18:30',
      '您已成功预订 老灶台川菜（静安店）\n时间：12月12日 周六 18:30\n'
          '人数：4位，大厅\n如需取消请提前2小时操作。',
      type: BookingType.restaurant,
    ),
    Labelled(
      _d,
      'notice@kuaidi-express.example.cn',
      '顺达快递',
      '您的包裹已发货',
      '您在 优品商城 购买的商品已发货。\n快递单号 SD1928374650\n'
          '预计 12月3日 送达，可在小程序查看物流轨迹。',
    ),
    Labelled(
      _s,
      'billing@yinyue-plus.example.cn',
      '云音乐',
      '会员自动续费成功',
      '您的黑胶VIP会员已自动续费。\n扣款金额 ¥15.00（连续包月）\n'
          '下次扣款日期 2027年1月1日\n如需取消自动续费，请前往 设置 > 会员中心。',
    ),
    Labelled(
      _a,
      'security@account.example.cn',
      '账户安全中心',
      '登录验证码',
      '您正在登录账号，验证码为 482913，5分钟内有效。如非本人操作，请立即修改密码。',
    ),
    Labelled(
      _p,
      'yuyue@kouqiang-clinic.example.cn',
      '微笑口腔诊所',
      '预约提醒：12月8日 10:00 洗牙',
      '您好，您已预约 12月8日（周二）上午10:00 口腔检查及洁牙，'
          '医生：李医生。请提前10分钟到达前台登记。',
    ),
    Labelled(
      null,
      'promo@fly-dongfang.example.cn',
      '东方蓝天航空',
      '冬季特惠：上海飞三亚 ¥399 起！',
      '限时三天！冬日暖阳特价机票，上海出发飞三亚、海口、昆明 ¥399 起。'
          '立即预订，享会员双倍积分。退订请回复 TD。',
      bulk: true,
    ),
    Labelled(
      null,
      'deals@lvxing-tour.example.cn',
      '畅游旅行',
      '云南6日跟团游 特价 ¥2999 含往返机票',
      '昆明-大理-丽江 6天5晚 纯玩团，含往返机票和四星酒店，'
          '每周六出发。名额有限，立即报名！',
      bulk: true,
    ),
    Labelled(
      null,
      'xiaomei.chen@mail.example.cn',
      '陈小梅',
      '周末聚餐的照片',
      '嗨，上周末的照片我整理好了，放在附件里。下次我们去爬山吧？',
    ),
  ],
  'zh-Hant': [
    Labelled(
      _b,
      'eticket@formosa-air.example.tw',
      '福爾摩沙航空',
      '電子機票收據 訂位代號 7QWERT',
      '親愛的旅客您好，您的機票已開立。\n航班 FA 802 台北桃園 TPE → 香港 HKG\n'
          '2026年12月22日 09:10 起飛\n票號 297-2401938822\n'
          '經濟艙 行李 23公斤\n請於起飛前 60 分鐘完成報到。',
      type: BookingType.flight,
    ),
    Labelled(
      _b,
      'service@thsr-ticket.example.tw',
      '高鐵訂票',
      '訂位完成通知 訂位代號 08812345',
      '您已完成高鐵訂位並付款。\n12/19（六）台北 08:16 → 左營 09:50\n'
          '車次 0617 標準車廂 6車 9A\n票價 NT\$1,490\n請於乘車前取票或使用手機票。',
      type: BookingType.train,
    ),
    Labelled(
      _b,
      'reservation@harbour-hotel.example.hk',
      '海港酒店',
      '訂房確認書 — 確認號碼 HK448120',
      '感謝您的預訂。\n入住日期：2026年12月30日\n退房日期：2027年1月2日\n'
          '豪華海景客房 1間，3晚，不含早餐\n總額 HK\$4,860（已付款）',
      type: BookingType.stay,
    ),
    Labelled(
      _b,
      'tix@kktix-show.example.tw',
      '售票網',
      '購票成功：冬季交響音樂會',
      '您的票券已成立。\n場次：2027/01/16（六）19:30 國家音樂廳\n'
          '座位：2樓 C區 3排 12號\n訂單編號 KT26011688\n入場請出示QR Code。',
      type: BookingType.event,
    ),
    Labelled(
      _b,
      'noreply@inline-booking.example.tw',
      '訂位系統',
      '您的訂位已確認：鼎香小館 12/14 19:00',
      '王小姐您好，已為您保留 12月14日（一）19:00，2位大人。\n'
          '餐廳將保留座位 10 分鐘，如需更改請來電。',
      type: BookingType.restaurant,
    ),
    Labelled(
      _d,
      'notify@heimao-delivery.example.tw',
      '黑貓宅配',
      '您的包裹即將配達',
      '您的包裹（託運單號 9071-2234-5561）已由物流中心發出，'
          '預計今日 14:00-18:00 配達，請留意收件。',
    ),
    Labelled(
      _s,
      'billing@stream-tv.example.tw',
      '影音串流',
      '您的訂閱已續訂 — 收據',
      '感謝您續訂高級方案。\n金額 NT\$390，扣款日期 2026/12/01\n'
          '下次續訂日 2027/01/01\n付款方式 信用卡末四碼 1123',
    ),
    Labelled(
      _a,
      'no-reply@account.example.tw',
      '帳戶服務',
      '重設您的密碼',
      '我們收到重設密碼的要求。請點擊下方連結設定新密碼，連結於 30 分鐘後失效。'
          '若您沒有提出要求，請忽略此信。',
    ),
    Labelled(
      _p,
      'clinic@kangjian.example.tw',
      '康健診所',
      '門診預約提醒',
      '您已預約 12月9日（三）下午 3:30 家醫科 陳醫師 門診，看診號 15號。'
          '請攜帶健保卡提前報到。',
    ),
    Labelled(
      null,
      'news@formosa-air.example.tw',
      '福爾摩沙航空',
      '早鳥優惠開跑！飛東京來回 NT\$7,999 起',
      '2027 春季早鳥機票限時開賣，台北飛東京、大阪、首爾來回 NT\$7,999 起。'
          '立即訂票，數量有限，售完為止。取消訂閱電子報',
      bulk: true,
    ),
    Labelled(
      null,
      'info@lion-travel-tour.example.tw',
      '雄獅假期',
      '北海道冬季雪祭 5日遊 限量優惠',
      '札幌雪祭、小樽運河、旭山動物園，五天四夜含機票與溫泉飯店，'
          '每人 NT\$36,900 起。立即報名享早鳥折扣！',
      bulk: true,
    ),
    Labelled(
      null,
      'mingzhe.lin@mail.example.tw',
      '林明哲',
      '回覆：下週會議時間',
      '嗨，下週二下午我可以，地點就在公司三樓會議室好嗎？謝謝！',
    ),
  ],
  'ja': [
    Labelled(
      _b,
      'reserve@sora-air.example.jp',
      'そら航空',
      '【ご予約確認】ご搭乗便のご案内',
      'このたびはそら航空をご利用いただきありがとうございます。\n'
          '予約番号 KX4821\n12月26日 SR 105 羽田 07:30 → 伊丹 08:45\n'
          '普通席 22A\nお支払い済み 15,900円\n当日は出発20分前までに保安検査場をお通りください。',
      type: BookingType.flight,
    ),
    Labelled(
      _b,
      'info@eki-net.example.jp',
      'えきねっと予約',
      '【予約完了】新幹線のご予約',
      'ご予約が完了しました。\n12月29日 のぞみ 23号 東京 09:30 → 新大阪 11:57\n'
          '7号車 12番E席（指定席）\n予約番号 3091\n受取コード 8812-3345',
      type: BookingType.train,
    ),
    Labelled(
      _b,
      'yoyaku@onsen-ryokan.example.jp',
      '湯けむりの宿 山水',
      'ご宿泊予約のご確認',
      '山田様\nこの度はご予約いただき誠にありがとうございます。\n'
          'チェックイン 2027年1月3日 15:00\nチェックアウト 2027年1月4日 10:00\n'
          '和室 1室 大人2名 1泊2食付き\n予約番号 YS-20270103-77',
      type: BookingType.stay,
    ),
    Labelled(
      _b,
      'ticket@pia-tickets.example.jp',
      'チケット販売',
      '【当選・購入完了】ライブチケットのお知らせ',
      'チケットのご購入が完了しました。\n公演日 2027年2月11日（木祝）開場 17:00 開演 18:00\n'
          '会場 さいたまスーパーアリーナ\nスタンド 210レベル 8列 33番\n'
          '電子チケットは公演前日に表示されます。',
      type: BookingType.event,
    ),
    Labelled(
      _b,
      'noreply@tabelog-yoyaku.example.jp',
      'ネット予約',
      'ご予約が確定しました（鮨 まつ田）',
      'ご予約内容\n店舗 鮨 まつ田 銀座店\n日時 12月18日（金）19:00\n人数 2名 カウンター\n'
          'キャンセルは前日までにお願いします。',
      type: BookingType.restaurant,
    ),
    Labelled(
      _d,
      'shipping@shop-mall.example.jp',
      'ショップモール',
      '【発送完了】ご注文の商品を発送しました',
      'ご注文番号 503-2219-7781 の商品を発送いたしました。\n配送業者 クロネコ配送\n'
          'お問い合わせ伝票番号 4412-8890-1123\nお届け予定日 12月4日',
    ),
    Labelled(
      _s,
      'billing@video-pass.example.jp',
      'ビデオパス',
      'ご請求のお知らせ（月額プラン）',
      'いつもご利用ありがとうございます。\n月額プラン 1,490円（税込）を12月1日にご請求しました。\n'
          '次回更新日 2027年1月1日\n解約はアカウント設定から行えます。',
    ),
    Labelled(
      _a,
      'security@id.example.jp',
      'アカウントセンター',
      '新しい端末からのログインがありました',
      '12月2日 21:14 に新しい端末からログインがありました。\n'
          'お心当たりがない場合は、すぐにパスワードを変更してください。',
    ),
    Labelled(
      _p,
      'info@salon-hair.example.jp',
      'ヘアサロン ルーチェ',
      'ご予約日前日のお知らせ',
      '明日 12月7日（月）14:00 カット＋カラー、担当 佐藤 でご予約を承っております。'
          'ご来店をお待ちしております。',
    ),
    Labelled(
      null,
      'mail@sora-air.example.jp',
      'そら航空',
      '【期間限定】国内線タイムセール 片道5,500円から',
      '年末年始もおトクに！対象路線が片道5,500円から。今すぐ予約して旅に出よう。'
          '配信停止はこちら',
      bulk: true,
    ),
    Labelled(
      null,
      'tour@jtb-holiday.example.jp',
      'ホリデーツアー',
      '沖縄3日間 ホテル＋航空券セット 29,800円～',
      '冬の沖縄で過ごす3日間。往復航空券とリゾートホテル2泊がセットで29,800円から。'
          '残りわずか、お早めにお申し込みください。',
      bulk: true,
    ),
    Labelled(
      null,
      'kenta.suzuki@mail.example.jp',
      '鈴木健太',
      'Re: 忘年会の件',
      'お疲れさまです。忘年会は19日の金曜でどうでしょうか？場所は前回と同じ店で考えています。',
    ),
  ],
  'es': [
    Labelled(
      _b,
      'confirmacion@vuela-iberia.example.es',
      'Vuela Peninsular',
      'Confirmación de tu vuelo - Localizador ZK7P2Q',
      'Hola Lucía, tu reserva está confirmada.\nVuelo VP 3421 Madrid (MAD) → '
          'Tenerife Norte (TFN)\nSábado 19 dic 2026, salida 07:40, llegada 09:15\n'
          'Pasajero: Lucía Martín\nTarifa Basic, asiento 14C\nTotal 128,40 €',
      type: BookingType.flight,
    ),
    Labelled(
      _b,
      'billetes@renfe-viajes.example.es',
      'Viajes Tren',
      'Tu billete de tren: Madrid - Barcelona',
      'Localizador: 4Q8Z1M\nIda: 22/12/2026 Madrid Puerta de Atocha 08:00 → '
          'Barcelona Sants 10:30\nTren AVE 03071, coche 6, plaza 08D, Turista\n'
          'Importe 67,90 €',
      type: BookingType.train,
    ),
    Labelled(
      _b,
      'reservas@hotel-alameda.example.es',
      'Hotel Alameda',
      'Confirmación de reserva n.º 55812',
      'Gracias por elegirnos.\nEntrada: 27/12/2026 (a partir de las 15:00)\n'
          'Salida: 30/12/2026 (antes de las 12:00)\nHabitación doble superior, '
          'desayuno incluido\nImporte total 342,00 € (pago en el hotel)',
      type: BookingType.stay,
    ),
    Labelled(
      _b,
      'entradas@taquilla-online.example.es',
      'Taquilla Online',
      'Tus entradas para el concierto',
      'Pedido 7781-22\nEvento: Orquesta del Sur en concierto\n'
          'Fecha: viernes 15 de enero de 2027, 20:30\nLugar: Auditorio Nacional, '
          'Sala Sinfónica\nPlatea, fila 9, butacas 11 y 12\nPresenta este código QR en la entrada.',
      type: BookingType.event,
    ),
    Labelled(
      _b,
      'reservas@mesa-libre.example.es',
      'MesaLibre',
      'Reserva confirmada en Casa Lola',
      'Tu reserva en Casa Lola está confirmada: sábado 12 de diciembre a las 21:30, '
          '3 personas. Si no puedes venir, cancela con antelación.',
      type: BookingType.restaurant,
    ),
    Labelled(
      _d,
      'envios@tienda-online.example.es',
      'TiendaOnline',
      'Tu pedido ha sido enviado',
      'Buenas noticias: tu pedido 402-118 ya está en camino.\n'
          'Transportista: Envíos Rápidos\nNúmero de seguimiento ER5582910ES\n'
          'Entrega estimada: jueves 3 de diciembre',
    ),
    Labelled(
      _s,
      'facturas@musica-stream.example.es',
      'Música Stream',
      'Recibo de tu suscripción Premium',
      'Hemos cobrado 10,99 € por tu plan Premium Individual.\nFecha de cargo: 1 dic 2026\n'
          'Próxima renovación: 1 ene 2027\nPuedes cancelar en cualquier momento desde tu cuenta.',
    ),
    Labelled(
      _a,
      'seguridad@cuenta.example.es',
      'Seguridad de la cuenta',
      'Código de verificación',
      'Tu código de verificación es 731 552. Caduca en 10 minutos. '
          'Si no has solicitado este código, ignora este correo.',
    ),
    Labelled(
      _p,
      'citas@clinica-dental.example.es',
      'Clínica Dental Sonrisa',
      'Recordatorio de cita',
      'Le recordamos su cita el martes 8 de diciembre a las 17:15 con la Dra. Gómez '
          '(revisión y limpieza). Para cambiarla llame al centro.',
    ),
    Labelled(
      null,
      'ofertas@vuela-iberia.example.es',
      'Vuela Peninsular',
      '¡Vuelos a Canarias desde 29 €! Solo este fin de semana',
      'Escápate al sol este invierno. Vuelos a Gran Canaria, Tenerife y Lanzarote '
          'desde 29 € por trayecto. Reserva ya, plazas limitadas. Darse de baja',
      bulk: true,
    ),
    Labelled(
      null,
      'viajes@circuitos-sol.example.es',
      'Circuitos Sol',
      'Circuito por Andalucía 7 días con hoteles y guía',
      'Sevilla, Córdoba y Granada en 7 días: hoteles de 4*, guía y autobús incluidos. '
          'Salidas todos los lunes desde 799 €. ¡Reserva tu plaza!',
      bulk: true,
    ),
    Labelled(
      null,
      'pablo.ruiz@correo.example.es',
      'Pablo Ruiz',
      'Re: cena del viernes',
      'Perfecto, nos vemos el viernes. ¿Llevo el postre o el vino? Un abrazo.',
    ),
  ],
  'ms': [
    Labelled(
      _b,
      'itinerari@terbang-asia.example.my',
      'Terbang Asia',
      'Pengesahan tempahan penerbangan anda - FR3KQ9',
      'Terima kasih kerana terbang bersama kami.\nKod tempahan: FR3KQ9\n'
          'Penerbangan TA 612 Kuala Lumpur (KUL) → Kota Kinabalu (BKI)\n'
          'Jumaat, 18 Dis 2026, berlepas 06:45, tiba 09:20\nTempat duduk 17F\n'
          'Jumlah dibayar RM 289.00',
      type: BookingType.flight,
    ),
    Labelled(
      _b,
      'tiket@ets-rail.example.my',
      'Rel Ekspres',
      'E-tiket anda: KL Sentral ke Ipoh',
      'Tiket anda telah disahkan.\nNo. tempahan: ET882134\n'
          'KL Sentral 08:30 → Ipoh 10:45, Sabtu 19 Dis 2026\n'
          'Koc C, tempat duduk 12A, Kelas Ekonomi\nHarga RM 46.00',
      type: BookingType.train,
    ),
    Labelled(
      _b,
      'tempahan@hotel-pantai.example.my',
      'Hotel Pantai Indah',
      'Pengesahan tempahan bilik',
      'Tempahan anda telah disahkan.\nDaftar masuk: 24 Dis 2026 (selepas 3:00 petang)\n'
          'Daftar keluar: 26 Dis 2026 (sebelum 12:00 tengah hari)\nBilik Deluxe Pemandangan Laut, '
          '2 malam\nNo. pengesahan HP-55120',
      type: BookingType.stay,
    ),
    Labelled(
      _b,
      'tiket@tiket-acara.example.my',
      'Tiket Acara',
      'Tiket konsert anda telah dikeluarkan',
      'Pesanan TA-90213\nKonsert Malam Irama, Ahad 10 Jan 2027, 8:00 malam\n'
          'Arena Bukit Jalil, Zon B, Baris 5, Tempat 21\nSila tunjukkan kod QR semasa masuk.',
      type: BookingType.event,
    ),
    Labelled(
      _b,
      'noreply@meja-restoran.example.my',
      'MejaKu',
      'Tempahan meja disahkan: Restoran Selera Kampung',
      'Tempahan anda untuk 4 orang pada Sabtu, 12 Dis, 7:30 malam di Restoran Selera Kampung '
          'telah disahkan. Sila tiba 10 minit lebih awal.',
      type: BookingType.restaurant,
    ),
    Labelled(
      _d,
      'notifikasi@pos-laju.example.my',
      'Pos Kilat',
      'Bungkusan anda dalam penghantaran',
      'Bungkusan anda dengan nombor pengesanan PK778812345MY sedang dihantar '
          'dan dijangka tiba hari ini. Jejak penghantaran dalam aplikasi.',
    ),
    Labelled(
      _s,
      'bil@langganan-tv.example.my',
      'Langganan TV',
      'Resit pembayaran langganan bulanan',
      'Pembayaran langganan bulanan anda telah diterima.\nJumlah: RM 49.90\n'
          'Tarikh: 1 Dis 2026\nPembaharuan seterusnya: 1 Jan 2027',
    ),
    Labelled(
      _a,
      'keselamatan@akaun.example.my',
      'Keselamatan Akaun',
      'Tetapkan semula kata laluan anda',
      'Kami menerima permintaan untuk menetapkan semula kata laluan akaun anda. '
          'Klik pautan di bawah dalam masa 30 minit. Jika bukan anda, abaikan e-mel ini.',
    ),
    Labelled(
      _p,
      'temujanji@klinik-sihat.example.my',
      'Klinik Sihat',
      'Peringatan temu janji',
      'Peringatan: temu janji anda dengan Dr. Aminah pada Rabu, 9 Dis 2026, jam 10:30 pagi. '
          'Sila hadir 15 minit lebih awal.',
    ),
    Labelled(
      null,
      'promosi@terbang-asia.example.my',
      'Terbang Asia',
      'JUALAN MEGA! Tambang serendah RM 39 sehala',
      'Jangan lepaskan peluang! Terbang ke Langkawi, Penang dan Bali serendah RM 39 sehala. '
          'Tempah sekarang, tempat terhad. Berhenti melanggan',
      bulk: true,
    ),
    Labelled(
      null,
      'pakej@cuti-ria.example.my',
      'Cuti Ria Travel',
      'Pakej percutian Bandung 4 hari 3 malam',
      'Pakej lengkap dengan tiket penerbangan, hotel dan pemandu pelancong. '
          'Bermula RM 1,299 seorang. Daftar segera untuk harga istimewa!',
      bulk: true,
    ),
    Labelled(
      null,
      'farid.hassan@mel.example.my',
      'Farid Hassan',
      'Re: makan tengah hari esok',
      'Boleh, kita jumpa pukul 1 di kedai biasa. Jangan lupa bawa dokumen tu ya.',
    ),
  ],
  'fr': [
    Labelled(
      _b,
      'confirmation@air-azur.example.fr',
      'Air Azur',
      'Votre carte d\'embarquement et votre itinéraire',
      'Bonjour Claire,\nRéférence de réservation : QH7M2D\nVol AZ 7214 Paris-Orly (ORY) → '
          'Nice (NCE)\nLundi 21 décembre 2026, départ 10:05, arrivée 11:35\n'
          'Siège 9A, bagage en soute inclus\nMontant payé : 112,00 €',
      type: BookingType.flight,
    ),
    Labelled(
      _b,
      'billets@rail-france.example.fr',
      'Rail France',
      'Vos e-billets pour votre voyage à Lyon',
      'Référence dossier : PLX4RT\nAller : mercredi 23/12/2026 Paris Gare de Lyon 07:56 → '
          'Lyon Part-Dieu 09:52\nTrain n° 6603, voiture 14, place 52, 2de classe\n'
          'Prix total 59,00 €',
      type: BookingType.train,
    ),
    Labelled(
      _b,
      'reservation@hotel-des-arts.example.fr',
      'Hôtel des Arts',
      'Confirmation de votre séjour',
      'Nous avons le plaisir de confirmer votre réservation n° 77231.\n'
          'Arrivée : 28 décembre 2026 — Départ : 31 décembre 2026\n'
          'Chambre double classique, petit-déjeuner inclus\nTotal : 465,00 €',
      type: BookingType.stay,
    ),
    Labelled(
      _b,
      'billetterie@salle-pleyel.example.fr',
      'Billetterie Concerts',
      'Vos billets pour le concert du 22 janvier',
      'Commande 55-8812\nConcert : Quatuor Lumière\nJeudi 22 janvier 2027, 20h00\n'
          'Catégorie 1, rang F, places 7 et 8\nPrésentez vos e-billets à l\'entrée.',
      type: BookingType.event,
    ),
    Labelled(
      _b,
      'noreply@reserver-table.example.fr',
      'RéserverTable',
      'Réservation confirmée : Le Petit Zinc',
      'Votre table pour 2 personnes est réservée le vendredi 11 décembre à 20h30 au Petit Zinc. '
          'En cas d\'empêchement, merci d\'annuler votre réservation.',
      type: BookingType.restaurant,
    ),
    Labelled(
      _d,
      'suivi@colis-express.example.fr',
      'Colis Express',
      'Votre colis est en cours de livraison',
      'Votre colis n° CE4471928FR est en cours de livraison et sera remis aujourd\'hui '
          'entre 9h et 13h. Suivez votre colis en ligne.',
    ),
    Labelled(
      _s,
      'factures@box-internet.example.fr',
      'Box Internet',
      'Votre facture de décembre est disponible',
      'Votre facture mensuelle de 29,99 € est disponible dans votre espace client. '
          'Elle sera prélevée le 5 décembre 2026.',
    ),
    Labelled(
      _a,
      'securite@compte.example.fr',
      'Sécurité du compte',
      'Nouvelle connexion à votre compte',
      'Une nouvelle connexion a été détectée le 2 décembre à 21h14 depuis un appareil Windows. '
          'Si ce n\'était pas vous, changez votre mot de passe.',
    ),
    Labelled(
      _p,
      'rdv@cabinet-kine.example.fr',
      'Cabinet de kinésithérapie',
      'Rappel de votre rendez-vous',
      'Rappel : vous avez rendez-vous le jeudi 10 décembre à 18h15 avec M. Durand. '
          'Merci de prévenir 24 h à l\'avance en cas d\'annulation.',
    ),
    Labelled(
      null,
      'newsletter@air-azur.example.fr',
      'Air Azur',
      'Les petits prix de l\'hiver : Paris – Marseille dès 39 €',
      'Envolez-vous à petit prix ! Des billets dès 39 € l\'aller simple sur nos lignes '
          'intérieures. Réservez vite, offre limitée. Se désabonner',
      bulk: true,
    ),
    Labelled(
      null,
      'offres@voyages-soleil.example.fr',
      'Voyages Soleil',
      'Circuit Maroc impérial 8 jours, vols inclus',
      'Découvrez Marrakech, Fès et Meknès en 8 jours avec vols, hôtels et guide '
          'francophone dès 990 €. Départs garantis chaque semaine.',
      bulk: true,
    ),
    Labelled(
      null,
      'julien.moreau@courriel.example.fr',
      'Julien Moreau',
      'Re: week-end à la montagne',
      'Super idée ! On peut partir samedi matin, je prends la voiture. Tu me dis pour les skis ?',
    ),
  ],
  'de': [
    Labelled(
      _b,
      'buchung@alpen-air.example.de',
      'Alpen Air',
      'Ihre Buchungsbestätigung – Buchungscode 6TRQ2X',
      'Guten Tag Herr Becker,\nFlug AA 1822 München (MUC) → Hamburg (HAM)\n'
          'Freitag, 18.12.2026, Abflug 06:50, Ankunft 08:05\nSitzplatz 11C\n'
          'Gesamtpreis 149,00 EUR',
      type: BookingType.flight,
    ),
    Labelled(
      _b,
      'tickets@bahn-reisen.example.de',
      'Bahn Reisen',
      'Ihre Fahrkarte: Köln Hbf – Berlin Hbf',
      'Auftragsnummer: 8841 2290 5512\nHinfahrt am 20.12.2026\nKöln Hbf ab 08:44 → '
          'Berlin Hbf an 13:12, ICE 845\nWagen 7, Platz 63, 2. Klasse\nSparpreis 49,90 €',
      type: BookingType.train,
    ),
    Labelled(
      _b,
      'reservierung@gasthof-post.example.at',
      'Gasthof zur Post',
      'Reservierungsbestätigung für Ihren Aufenthalt',
      'Vielen Dank für Ihre Buchung.\nAnreise: 27.12.2026 ab 15 Uhr\n'
          'Abreise: 02.01.2027 bis 10 Uhr\nDoppelzimmer mit Frühstück, 6 Nächte\n'
          'Reservierungsnummer GP-2026-311',
      type: BookingType.stay,
    ),
    Labelled(
      _b,
      'service@ticket-zentrale.example.de',
      'Ticket Zentrale',
      'Ihre Tickets für das Konzert am 30.01.2027',
      'Bestellnummer 441-88213\nVeranstaltung: Philharmonie Nord – Neujahrskonzert\n'
          'Samstag, 30.01.2027, 19:30 Uhr\nParkett links, Reihe 12, Platz 4 und 5\n'
          'Bitte zeigen Sie das E-Ticket am Einlass vor.',
      type: BookingType.event,
    ),
    Labelled(
      _b,
      'noreply@tisch-reservieren.example.de',
      'TischFrei',
      'Ihre Reservierung im Restaurant Lindenhof',
      'Ihre Tischreservierung ist bestätigt: Samstag, 12.12., 19:00 Uhr, 4 Personen. '
          'Bitte sagen Sie rechtzeitig ab, falls Sie verhindert sind.',
      type: BookingType.restaurant,
    ),
    Labelled(
      _d,
      'versand@shop-elektro.example.de',
      'Elektro Shop',
      'Ihre Bestellung wurde versandt',
      'Ihre Bestellung 30018822 ist unterwegs.\nSendungsnummer 00340434161234567890\n'
          'Voraussichtliche Zustellung: Donnerstag, 03.12.',
    ),
    Labelled(
      _s,
      'rechnung@mobilfunk-plus.example.de',
      'Mobilfunk Plus',
      'Ihre Mobilfunkrechnung für Dezember',
      'Ihre Rechnung über 24,99 € für den Tarif Allnet M steht im Kundenportal bereit. '
          'Der Betrag wird am 05.12.2026 abgebucht.',
    ),
    Labelled(
      _a,
      'sicherheit@konto.example.de',
      'Kontosicherheit',
      'Ihr Bestätigungscode',
      'Ihr Bestätigungscode lautet 447 120. Er ist 10 Minuten gültig. '
          'Geben Sie diesen Code niemals weiter.',
    ),
    Labelled(
      _p,
      'termine@praxis-mueller.example.de',
      'Praxis Dr. Müller',
      'Terminerinnerung',
      'Wir erinnern Sie an Ihren Termin am Mittwoch, 09.12.2026 um 08:30 Uhr. '
          'Bitte bringen Sie Ihre Versichertenkarte mit.',
    ),
    Labelled(
      null,
      'newsletter@alpen-air.example.de',
      'Alpen Air',
      'Winter-Sale: Flüge nach Mallorca ab 39 €',
      'Jetzt zugreifen! Nur bis Sonntag: Flüge ab 39 € pro Strecke nach Mallorca, '
          'Teneriffa und Lissabon. Jetzt buchen. Newsletter abbestellen',
      bulk: true,
    ),
    Labelled(
      null,
      'angebote@rundreisen-welt.example.de',
      'Rundreisen Welt',
      'Rundreise Norwegen 9 Tage inkl. Flug und Hurtigruten',
      'Erleben Sie die Fjorde Norwegens: 9 Tage mit Flug, Hotels und Schiffspassage '
          'ab 1.899 € p. P. Jetzt Frühbucherrabatt sichern!',
      bulk: true,
    ),
    Labelled(
      null,
      'anna.schneider@post.example.de',
      'Anna Schneider',
      'Re: Geburtstag am Samstag',
      'Hallo! Ich komme gerne, bringe einen Kuchen mit. Soll ich noch jemanden mitbringen?',
    ),
  ],
};
