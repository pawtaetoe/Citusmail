// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// Synthetic mail in languages the rest of the generator does not write:
/// Chinese (Simplified and Traditional), Japanese, Spanish and Malay, one
/// set of templates per class and language. Only the model that reads
/// the embedding trains on it (`MailModel` with vectors); the held-out
/// sets (test/) are written apart from it, with other companies and
/// wording. Every company, person, code and amount is made up.
library;

import 'package:mail_sort/mail_sort.dart';

import 'rng.dart';
import 'synthetic_mail.dart';
import 'synthetic_parts.dart';

/// One language's words for the placeholders.
final class _Pack {
  const _Pack({
    required this.tld,
    required this.people,
    required this.cities,
    required this.items,
    required this.date,
    required this.money,
  });

  final String tld;
  final List<String> people;
  final List<String> cities;
  final List<String> items;
  final String Function(Rng r, DateTime d) date;
  final String Function(Rng r, double amount) money;
}

String _n(int v) {
  final s = v.toString();
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
    out.write(s[i]);
  }
  return out.toString();
}

const _wdZh = ['一', '二', '三', '四', '五', '六', '日'];
const _wdJa = ['月', '火', '水', '木', '金', '土', '日'];
const _monthsEs = [
  'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', //
  'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre', //
];
const _monthsMs = [
  'Januari', 'Februari', 'Mac', 'April', 'Mei', 'Jun', 'Julai', //
  'Ogos', 'September', 'Oktober', 'November', 'Disember', //
];

final _packs = <String, _Pack>{
  'zh-Hans': _Pack(
    tld: 'example.cn',
    people: ['张伟', '李娜', '王芳', '刘洋', '陈静', '杨磊', '赵敏', '黄勇'],
    cities: ['北京', '上海', '广州', '深圳', '成都', '西安', '重庆', '南京', '厦门'],
    items: ['无线耳机', '保温杯', '运动鞋', '台灯', '充电宝', '羽绒服', '咖啡豆'],
    date: (r, d) => switch (r.below(4)) {
      0 => '${d.month}月${d.day}日',
      1 => '${d.year}年${d.month}月${d.day}日',
      2 => '${d.year}-${two(d.month)}-${two(d.day)}',
      _ => '${d.month}月${d.day}日（周${_wdZh[d.weekday - 1]}）',
    },
    money: (r, a) => r.chance(0.6)
        ? '¥${_n(a.round())}${r.chance(0.5) ? '.00' : ''}'
        : '${a.round()}元',
  ),
  'zh-Hant': _Pack(
    tld: 'example.tw',
    people: ['陳怡君', '林志明', '黃淑芬', '張家豪', '李美玲', '王建宏', '吳佩珊'],
    cities: ['台北', '台中', '高雄', '台南', '新竹', '香港', '花蓮', '桃園'],
    items: ['藍牙喇叭', '咖啡機', '登山背包', '保濕乳液', '機械鍵盤', '電動牙刷'],
    date: (r, d) => switch (r.below(3)) {
      0 => '${d.month}月${d.day}日',
      1 => '${d.year}/${two(d.month)}/${two(d.day)}',
      _ => '${d.year}年${d.month}月${d.day}日（${_wdZh[d.weekday - 1]}）',
    },
    money: (r, a) =>
        r.chance(0.7) ? 'NT\$${_n(a.round() * 4)}' : 'HK\$${_n(a.round())}',
  ),
  'ja': _Pack(
    tld: 'example.jp',
    people: ['佐藤 健', '鈴木 花子', '高橋 誠', '田中 美咲', '伊藤 大輔', '渡辺 結衣'],
    cities: ['東京', '大阪', '名古屋', '福岡', '札幌', '京都', '仙台', '広島'],
    items: ['ワイヤレスイヤホン', '電気ケトル', 'ランニングシューズ', '加湿器', '収納ボックス'],
    date: (r, d) => switch (r.below(3)) {
      0 => '${d.month}月${d.day}日(${_wdJa[d.weekday - 1]})',
      1 => '${d.year}年${d.month}月${d.day}日',
      _ => '${d.year}/${two(d.month)}/${two(d.day)}',
    },
    money: (r, a) =>
        r.chance(0.5) ? '¥${_n(a.round() * 20)}' : '${_n(a.round() * 20)}円',
  ),
  'es': _Pack(
    tld: 'example.es',
    people: [
      'Lucía García',
      'Javier Martín',
      'Carmen López',
      'Diego Sánchez',
      'Elena Romero',
      'Pablo Navarro',
      'Sofía Torres',
    ],
    cities: [
      'Madrid',
      'Barcelona',
      'Sevilla',
      'Valencia',
      'Bilbao',
      'Málaga',
      'Ciudad de México',
      'Bogotá',
      'Lima',
    ],
    items: [
      'auriculares inalámbricos',
      'cafetera',
      'zapatillas de running',
      'mochila',
      'lámpara de escritorio',
      'altavoz',
    ],
    date: (r, d) => switch (r.below(3)) {
      0 => '${d.day} de ${_monthsEs[d.month - 1]} de ${d.year}',
      1 => '${two(d.day)}/${two(d.month)}/${d.year}',
      _ => '${d.day} ${_monthsEs[d.month - 1].substring(0, 3)}.',
    },
    money: (r, a) => r.chance(0.7)
        ? '${a.toStringAsFixed(2).replaceAll('.', ',')} €'
        : '\$${_n(a.round() * 18)} MXN',
  ),
  'ms': _Pack(
    tld: 'example.my',
    people: [
      'Ahmad Faizal',
      'Nurul Aina',
      'Siti Hajar',
      'Muhammad Hafiz',
      'Tan Wei Ling',
      'Kavitha Raj',
      'Aiman Hakim',
    ],
    cities: [
      'Kuala Lumpur',
      'Pulau Pinang',
      'Johor Bahru',
      'Kota Kinabalu',
      'Kuching',
      'Melaka',
      'Ipoh',
      'Langkawi',
    ],
    items: [
      'fon kepala',
      'periuk nasi',
      'kasut sukan',
      'beg galas',
      'kipas meja',
      'cawan termos',
    ],
    date: (r, d) => switch (r.below(3)) {
      0 => '${d.day} ${_monthsMs[d.month - 1]} ${d.year}',
      1 => '${two(d.day)}/${two(d.month)}/${d.year}',
      _ => '${d.day} ${_monthsMs[d.month - 1].substring(0, 3)}',
    },
    money: (r, a) => 'RM${a.toStringAsFixed(2)}',
  ),
};

/// One template: senders (name, local part of the address), subjects
/// and body lines; each line is a choice of wordings, and an empty
/// wording leaves the line out.
typedef _T = ({
  List<(String, String)> senders,
  List<String> subjects,
  List<List<String>> lines,
  bool bulk,
});

_T _t(
  List<(String, String)> senders,
  List<String> subjects,
  List<List<String>> lines, {
  bool bulk = false,
}) => (senders: senders, subjects: subjects, lines: lines, bulk: bulk);

/// The templates, by class and language.
final _templates = <MailClass, Map<String, List<_T>>>{
  MailClass.flight: {
    'zh-Hans': [
      _t(
        [('云程航空', 'ticket@yuncheng-air'), ('海鸥航空', 'service@haiou-air')],
        ['机票出票成功 订单{ref}', '您的航班行程确认：{city}-{city2}', '电子客票已出票，请查收'],
        [
          ['尊敬的旅客{person}：', '您好，'],
          ['您预订的机票已出票成功。', '您的航班信息如下：'],
          [
            '航班号 {flight}，{date} {time} 从{city}起飞，{time2} 抵达{city2}',
            '{city} → {city2}  航班 {flight}  {date} {time}',
          ],
          ['票号 {num13}', '电子客票号：{num13}'],
          ['舱位：经济舱  行李额 20kg', '舱位：公务舱', ''],
          ['请于起飞前90分钟到达机场办理值机手续。', '可在线选座并办理值机。'],
        ],
      ),
    ],
    'zh-Hant': [
      _t(
        [('華信遠航', 'eticket@huaxin-air'), ('星島航空', 'booking@xingdao-air')],
        ['您的電子機票 訂位代號 {ref}', '航班確認：{city} 飛 {city2}', '行程確認單'],
        [
          ['親愛的{person} 旅客您好：', '感謝您的訂購。'],
          ['您的機票已開立完成。', '以下為您的航班資訊：'],
          ['航班 {flight}　{date} {time} {city} 起飛，{time2} 抵達 {city2}'],
          ['機票號碼 {num13}', '訂位代號 {ref}'],
          ['托運行李 30公斤', '經濟艙', ''],
          ['請於起飛前 2 小時抵達機場辦理報到。', '可於起飛前 24 小時線上報到。'],
        ],
      ),
    ],
    'ja': [
      _t(
        [('あおぞらエア', 'booking@aozora-air'), ('ミナトエアライン', 'ticket@minato-air')],
        ['【予約完了】航空券のご購入ありがとうございます', 'ご搭乗のご案内（{city} → {city2}）', 'eチケットお客様控え'],
        [
          ['{person} 様', 'いつもご利用ありがとうございます。'],
          ['航空券のご購入が完了しました。', '以下の内容でご予約を承りました。'],
          ['便名 {flight}　{date} {time} {city}発 → {time2} {city2}着'],
          ['予約番号：{ref}', '航空券番号：{num13}'],
          ['座席：{seat}（普通席）', '受託手荷物 20kgまで', ''],
          ['出発時刻の20分前までに保安検査場をお通りください。'],
        ],
      ),
    ],
    'es': [
      _t(
        [
          ('Aerolíneas Brisa', 'reservas@brisa-air'),
          ('Vuela Sur', 'billetes@vuelasur'),
        ],
        [
          'Confirmación de tu vuelo a {city2}',
          'Tu tarjeta de embarque y billete electrónico',
          'Reserva confirmada: localizador {ref}',
        ],
        [
          ['Hola {person}:', 'Estimado/a cliente:'],
          [
            'Tu reserva de vuelo está confirmada.',
            'Gracias por volar con nosotros.',
          ],
          ['Vuelo {flight} · {city} {time} → {city2} {time2} · {date}'],
          ['Localizador: {ref}', 'Número de billete: {num13}'],
          [
            'Equipaje facturado: 1 maleta de 23 kg',
            'Tarifa Básica, solo equipaje de mano',
            '',
          ],
          ['Puedes hacer el check-in online 24 horas antes de la salida.'],
        ],
      ),
    ],
    'ms': [
      _t(
        [
          ('Awan Biru Airways', 'tempahan@awanbiru-air'),
          ('Langit Air', 'eticket@langit-air'),
        ],
        [
          'Pengesahan tempahan penerbangan {ref}',
          'E-tiket anda: {city} ke {city2}',
          'Jadual penerbangan anda',
        ],
        [
          ['Kepada {person},', 'Terima kasih kerana memilih kami.'],
          ['Tempahan penerbangan anda telah disahkan.'],
          [
            'Penerbangan {flight}, {date}, berlepas {city} {time}, tiba {city2} {time2}',
          ],
          ['Kod tempahan: {ref}', 'Nombor e-tiket: {num13}'],
          ['Bagasi daftar masuk 20kg', 'Tempat duduk {seat}', ''],
          ['Sila daftar masuk dalam talian 48 jam sebelum berlepas.'],
        ],
      ),
    ],
  },
  MailClass.train: {
    'zh-Hans': [
      _t(
        [('铁路12306', 'ticket@tielu-booking'), ('高铁出行', 'noreply@gaotie-go')],
        ['车票购买成功', '订单{ref}：{date} {city}-{city2}', '您的火车票已出票'],
        [
          ['您好，{person}：'],
          ['您已购买 {date} {train} 次列车，{city}站 {time} 开，{city2}站 {time2} 到。'],
          ['{carriage}车{seat}号 二等座，票价 {amount}', '一等座 {carriage}车 {seat}号'],
          ['取票号 {ref}', '订单号 {num10}'],
          ['请携带购票时使用的有效身份证件进站乘车。'],
        ],
      ),
    ],
    'zh-Hant': [
      _t(
        [('高鐵快訂', 'ticket@gaotie-quick'), ('台鐵網路訂票', 'service@railway-tw')],
        ['訂票成功通知 {ref}', '{date} {city}→{city2} 車票', '您的乘車資訊'],
        [
          ['{person} 您好：'],
          ['車次 {train}　{date}　{city} {time} 開 → {city2} {time2} 到'],
          ['{carriage}車 {seat} 座位，票價 {amount}'],
          ['訂位代號 {num8}', '取票號碼 {num8}'],
          ['請於發車前完成取票，或出示手機票乘車。'],
        ],
      ),
    ],
    'ja': [
      _t(
        [('みどり鉄道', 'eki@midori-rail'), ('新幹線ネット予約', 'yoyaku@shinkansen-net')],
        [
          '【予約確定】乗車券・特急券のご予約',
          '{date} {city} → {city2} のご予約内容',
          'きっぷのご予約ありがとうございます',
        ],
        [
          ['{person} 様'],
          ['以下の列車のご予約が完了しました。'],
          ['{date} {train}号　{city} {time}発 → {city2} {time2}着'],
          ['{carriage}号車 {seat}番 指定席', '普通車 指定席 {carriage}号車'],
          ['お支払い金額 {amount}', '予約番号 {num6}'],
          ['駅の券売機でQRコードをかざしてきっぷをお受け取りください。'],
        ],
      ),
    ],
    'es': [
      _t(
        [
          ('Trenes Meridiano', 'billetes@meridiano-tren'),
          ('Ferrocarril Norte', 'viajes@fnorte'),
        ],
        [
          'Tu billete de tren {city} - {city2}',
          'Confirmación de compra: {date}',
          'Billete electrónico localizador {ref}',
        ],
        [
          ['Hola {person},'],
          ['Gracias por tu compra. Estos son los datos de tu viaje:'],
          [
            'Tren {train} · Salida {city} {time} · Llegada {city2} {time2}',
            'Ida: {date}, {city} → {city2}, {time}',
          ],
          ['Coche {carriage}, plaza {seat}, clase turista'],
          ['Importe: {amount}', 'Localizador: {ref}'],
          ['Presenta el código QR en el acceso a andenes.'],
        ],
      ),
    ],
    'ms': [
      _t(
        [
          ('Keretapi Laju Nusantara', 'tiket@klnusa'),
          ('ETS Rail', 'tempahan@ets-rel'),
        ],
        [
          'Tiket kereta api anda: {city} - {city2}',
          'Pengesahan pembelian tiket {ref}',
          'Butiran perjalanan {date}',
        ],
        [
          ['Salam {person},'],
          ['Pembelian tiket anda berjaya.'],
          ['Tren {train}, {date}: bertolak {city} {time}, tiba {city2} {time2}'],
          ['Koc {carriage}, tempat duduk {seat}'],
          ['Jumlah: {amount}', 'No. tempahan: {ref}'],
          ['Sila tunjukkan kod QR semasa menaiki tren.'],
        ],
      ),
    ],
  },
  MailClass.stay: {
    'zh-Hans': [
      _t(
        [('栖云酒店', 'booking@qiyun-hotel'), ('旅途客栈', 'order@lvtu-inn')],
        ['酒店预订确认 {ref}', '您的入住信息：{city} {date}', '预订成功，期待您的光临'],
        [
          ['尊敬的{person}：'],
          ['您在{city}的酒店预订已确认。'],
          ['入住：{date} 14:00后', '入住日期 {date}，共{nights}晚'],
          ['离店：{date2} 12:00前'],
          ['房型：豪华双床房 1间', '房型：大床房，含早餐', ''],
          ['订单号 {ref}，房费 {amount}', '总价 {amount}（到店付款）'],
        ],
      ),
    ],
    'zh-Hant': [
      _t(
        [('晴川旅店', 'reserve@qingchuan-hotel'), ('山嵐民宿', 'booking@shanlan-bnb')],
        ['訂房確認 {ref}', '您的住宿資訊：{city}', '感謝您的預訂'],
        [
          ['{person} 您好，'],
          ['您的訂房已成功。'],
          ['入住日期 {date} 15:00 起，退房 {date2} 11:00 前'],
          ['標準雙人房 1 間，{nights} 晚', '家庭四人房，含早餐'],
          ['訂單編號 {ref}', '總金額 {amount}'],
        ],
      ),
    ],
    'ja': [
      _t(
        [('ホテル潮見', 'reserve@shiomi-hotel'), ('旅館はなぶさ', 'info@hanabusa-ryokan')],
        ['【予約確認】ご宿泊のご案内', 'ご予約ありがとうございます（{date}）', '{city} ご宿泊予約完了のお知らせ'],
        [
          ['{person} 様'],
          ['この度はご予約いただき誠にありがとうございます。'],
          ['チェックイン：{date} 15:00〜', 'ご宿泊日：{date}より{nights}泊'],
          ['チェックアウト：{date2} 10:00'],
          ['お部屋：和室 10畳（朝食付き）', 'ツインルーム 禁煙'],
          ['予約番号：{ref}', '宿泊料金合計：{amount}'],
        ],
      ),
    ],
    'es': [
      _t(
        [
          ('Hotel Mirador', 'reservas@hotelmirador'),
          ('Casa Rural El Olivo', 'hola@elolivo-rural'),
        ],
        [
          'Confirmación de tu reserva en {city}',
          'Reserva {ref} confirmada',
          'Te esperamos el {date}',
        ],
        [
          ['Hola {person}:'],
          ['Tu reserva está confirmada.'],
          [
            'Entrada: {date} a partir de las 15:00',
            'Llegada: {date} · {nights} noches',
          ],
          ['Salida: {date2} antes de las 12:00'],
          [
            'Habitación doble superior, desayuno incluido',
            'Apartamento con dos dormitorios',
            '',
          ],
          ['Número de reserva: {ref}', 'Precio total: {amount}'],
        ],
      ),
    ],
    'ms': [
      _t(
        [
          ('Hotel Seri Pantai', 'tempahan@seripantai'),
          ('Resort Bukit Damai', 'reservasi@bukitdamai'),
        ],
        [
          'Pengesahan tempahan bilik {ref}',
          'Penginapan anda di {city}',
          'Terima kasih atas tempahan anda',
        ],
        [
          ['Kepada {person},'],
          ['Tempahan penginapan anda telah disahkan.'],
          [
            'Daftar masuk: {date}, 3.00 petang',
            'Tarikh masuk {date}, {nights} malam',
          ],
          ['Daftar keluar: {date2}, 12.00 tengah hari'],
          ['Bilik Deluxe King, termasuk sarapan'],
          ['No. tempahan: {ref}', 'Jumlah: {amount}'],
        ],
      ),
    ],
  },
  MailClass.event: {
    'zh-Hans': [
      _t(
        [('乐享票务', 'tickets@lexiang-piao'), ('星光剧场', 'box@xingguang-theatre')],
        ['购票成功：{show}', '您的电子票已出票', '演出门票订单{ref}'],
        [
          ['亲爱的观众：', '{person}，您好！'],
          ['您购买的《{show}》门票已出票。'],
          ['时间：{date} {time}', '演出时间 {date} 19:30'],
          ['场馆：{city}大剧院 {seat}', '座位：A区 {num2}排 {num2}号'],
          ['订单号 {ref}', '票价 {amount} × 2'],
          ['入场时请出示电子票二维码。'],
        ],
      ),
    ],
    'zh-Hant': [
      _t(
        [('樂聲售票', 'tickets@yuesheng-tix'), ('城市展演中心', 'service@city-arts')],
        ['購票完成：{show}', '您的電子票券', '訂單 {ref} 付款成功'],
        [
          ['{person} 您好：'],
          ['感謝購買《{show}》票券。'],
          ['演出日期 {date} {time}', '場次：{date} 晚場'],
          ['座位 B區 {num2}排 {num2}號', '全票 2 張'],
          ['訂單編號 {ref}，金額 {amount}'],
          ['請於入場時出示 QR Code 電子票。'],
        ],
      ),
    ],
    'ja': [
      _t(
        [('チケットこまち', 'info@ticket-komachi'), ('みなとホール', 'ticket@minato-hall')],
        ['【チケット購入完了】{show}', '公演チケットのご案内', 'お申込み内容のご確認（{date}公演）'],
        [
          ['{person} 様'],
          ['「{show}」のチケットのご購入ありがとうございます。'],
          ['公演日時：{date} 開場 {time}', '日時：{date} {time}開演'],
          ['会場：{city}市民ホール', '座席：1階 {num2}列 {num2}番'],
          ['受付番号 {num8}', 'お支払い金額 {amount}'],
          ['当日は電子チケットをスマートフォンでご提示ください。'],
        ],
      ),
    ],
    'es': [
      _t(
        [
          ('Entradas Ya', 'entradas@entradasya'),
          ('Teatro del Puerto', 'taquilla@teatropuerto'),
        ],
        [
          'Tus entradas para {show}',
          'Compra confirmada: {show}',
          'Pedido {ref}: tus entradas',
        ],
        [
          ['Hola {person}:'],
          ['Gracias por tu compra. Aquí tienes tus entradas.'],
          ['{show} · {date} · {time}', 'Fecha: {date}, puertas a las {time}'],
          [
            'Recinto: Auditorio de {city}',
            'Fila {num2}, butacas {num2} y {num2}',
          ],
          ['Total pagado: {amount}', 'Número de pedido: {ref}'],
          ['Muestra el código QR en la entrada.'],
        ],
      ),
    ],
    'ms': [
      _t(
        [
          ('TiketKita', 'tiket@tiketkita'),
          ('Dewan Seni Kota', 'tiket@dewanseni'),
        ],
        [
          'Tiket anda: {show}',
          'Pembelian tiket berjaya',
          'E-tiket untuk {date}',
        ],
        [
          ['Hai {person},'],
          ['Terima kasih kerana membeli tiket {show}.'],
          ['Tarikh: {date}, {time}', 'Pintu dibuka {time}'],
          ['Tempat: Arena {city}', 'Zon B, baris {num2}, kerusi {num2}'],
          ['No. pesanan: {ref}', 'Jumlah: {amount}'],
          ['Sila imbas kod QR di pintu masuk.'],
        ],
      ),
    ],
  },
  MailClass.restaurant: {
    'zh-Hans': [
      _t(
        [('美食订座', 'notice@meishi-dingzuo'), ('悦味餐厅', 'yuding@yuewei-canting')],
        ['订座成功：{date} {time}', '您的餐厅预订已确认', '{restaurant} 预订提醒'],
        [
          ['您好，'],
          ['您已成功预订 {restaurant}。'],
          ['时间：{date} {time}', '用餐时间 {date} 晚上{time}'],
          ['人数：{num1}位', '{num1}人，包间'],
          ['座位将为您保留15分钟，如需取消请提前联系餐厅。'],
        ],
      ),
    ],
    'zh-Hant': [
      _t(
        [
          ('訂位小幫手', 'notify@dingwei-helper'),
          ('食光餐廳', 'booking@shiguang-dining'),
        ],
        ['訂位確認：{restaurant}', '您的訂位已完成', '{date} {time} 用餐提醒'],
        [
          ['{person} 您好，'],
          ['您在 {restaurant} 的訂位已確認。'],
          ['日期 {date}　時間 {time}　人數 {num1} 位'],
          ['座位保留 10 分鐘，如需修改請來電。'],
        ],
      ),
    ],
    'ja': [
      _t(
        [
          ('グルメ予約ナビ', 'yoyaku@gourmet-navi'),
          ('割烹たちばな', 'info@tachibana-kappo'),
        ],
        ['【ご予約確定】{restaurant}', 'ご来店予約のお知らせ', '{date} {time} ご予約内容'],
        [
          ['{person} 様'],
          ['{restaurant} のご予約が確定しました。'],
          ['日時：{date} {time}', 'ご来店日時 {date} {time}〜'],
          ['人数：{num1}名様　コース：おまかせ'],
          ['キャンセルの際は前日までにご連絡ください。'],
        ],
      ),
    ],
    'es': [
      _t(
        [
          ('ReservaMesa', 'confirmacion@reservamesa'),
          ('Restaurante La Brasa', 'reservas@labrasa'),
        ],
        [
          'Reserva confirmada en {restaurant}',
          'Tu mesa para el {date}',
          'Recordatorio de tu reserva',
        ],
        [
          ['Hola {person}:'],
          ['Tu reserva en {restaurant} está confirmada.'],
          ['Fecha: {date} · Hora: {time} · Comensales: {num1}'],
          [
            'Mantendremos tu mesa 15 minutos.',
            'Si no puedes venir, cancela desde la app.',
          ],
        ],
      ),
    ],
    'ms': [
      _t(
        [
          ('MejaKu', 'tempahan@mejaku'),
          ('Restoran Selera Kampung', 'tempah@seleraKampung'),
        ],
        [
          'Tempahan meja disahkan: {restaurant}',
          'Peringatan tempahan anda',
          'Meja untuk {num1} orang pada {date}',
        ],
        [
          ['Hai {person},'],
          ['Tempahan meja anda di {restaurant} telah disahkan.'],
          ['Tarikh: {date}, masa: {time}, {num1} orang'],
          ['Meja akan disimpan selama 15 minit.'],
        ],
      ),
    ],
  },
  MailClass.car: {
    'zh-Hans': [
      _t(
        [('驰行租车', 'order@chixing-zuche'), ('畅游租车', 'service@changyou-car')],
        ['租车订单确认 {ref}', '您的取车信息', '{city} 租车预订成功'],
        [
          ['尊敬的{person}：'],
          ['您的租车订单已确认。'],
          ['取车：{date} {time} {city}机场门店', '取车时间 {date} {time}'],
          ['还车：{date2} {time2} 同一门店'],
          ['车型：大众朗逸或同级 自动挡', '车型：SUV 5座'],
          ['订单号 {ref}，租金 {amount}', '取车时请携带驾驶证和身份证。'],
        ],
      ),
    ],
    'zh-Hant': [
      _t(
        [('飛馳租車', 'booking@feichi-rent'), ('環島租車', 'order@huandao-car')],
        ['租車預約確認 {ref}', '您的取車資訊', '租車訂單已成立'],
        [
          ['{person} 您好：'],
          ['取車 {date} {time}　{city}站前門市'],
          ['還車 {date2} {time2}'],
          ['車型 Toyota Altis 或同級', '休旅車 7 人座'],
          ['預約編號 {ref}，租金 {amount}', '請攜帶駕照與身分證件取車。'],
        ],
      ),
    ],
    'ja': [
      _t(
        [
          ('はやてレンタカー', 'reserve@hayate-rentacar'),
          ('みちのくレンタ', 'info@michinoku-renta'),
        ],
        ['【予約完了】レンタカーのご予約', 'ご予約内容のご確認（{date}貸出）', 'レンタカー予約番号 {num8}'],
        [
          ['{person} 様'],
          ['レンタカーのご予約ありがとうございます。'],
          ['貸出：{date} {time} {city}駅前店', '出発日時 {date} {time}'],
          ['返却：{date2} {time2}'],
          ['車両クラス：コンパクト（禁煙）', 'ETC車載器・カーナビ付き'],
          ['予約番号 {num8}', '料金合計 {amount}'],
        ],
      ),
    ],
    'es': [
      _t(
        [
          ('Alquila Ruta', 'reservas@alquilaruta'),
          ('CocheYa', 'confirmacion@cocheya'),
        ],
        [
          'Tu reserva de coche de alquiler {ref}',
          'Recogida en {city} el {date}',
          'Confirmación de alquiler',
        ],
        [
          ['Hola {person}:'],
          ['Tu coche de alquiler está reservado.'],
          ['Recogida: {date}, {time}, oficina del aeropuerto de {city}'],
          ['Devolución: {date2}, {time2}'],
          [
            'Grupo C: Seat León o similar, cambio manual',
            'SUV automático o similar',
          ],
          [
            'Número de reserva: {ref}',
            'Precio total: {amount}, kilometraje ilimitado',
          ],
        ],
      ),
    ],
    'ms': [
      _t(
        [
          ('SewaKereta Pantas', 'tempahan@sewapantas'),
          ('Kereta Kita Rental', 'info@keretakita'),
        ],
        [
          'Pengesahan sewa kereta {ref}',
          'Butiran pengambilan kereta',
          'Tempahan kereta anda di {city}',
        ],
        [
          ['Kepada {person},'],
          ['Tempahan sewa kereta anda telah disahkan.'],
          ['Ambil: {date}, {time}, kaunter lapangan terbang {city}'],
          ['Pulang: {date2}, {time2}'],
          ['Kereta: Perodua Bezza atau setaraf', 'MPV 7 tempat duduk'],
          ['No. tempahan {ref}', 'Jumlah sewa {amount}'],
        ],
      ),
    ],
  },
  MailClass.delivery: {
    'zh-Hans': [
      _t(
        [('迅达快运', 'notice@xunda-express'), ('好物商城', 'order@haowu-mall')],
        ['您的订单已发货', '包裹正在派送中', '快递单号 {num12} 物流更新'],
        [
          ['亲，您购买的{item}已发货。', '您好，您的包裹正在派送中。'],
          ['快递公司：迅达快运  运单号 {num12}'],
          ['预计 {date} 送达', '今日 {time} 前送达，请保持电话畅通。'],
          ['可在App"我的订单"中查看物流详情。'],
        ],
      ),
    ],
    'zh-Hant': [
      _t(
        [('速達物流', 'notify@suda-logistics'), ('好買網', 'service@haomai-shop')],
        ['您的訂單已出貨', '包裹配送通知', '包裹已送達超商'],
        [
          ['{person} 您好，'],
          ['您訂購的{item}已出貨。', '您的包裹已抵達門市，請於 7 日內取件。'],
          ['物流單號 {num12}'],
          ['預計 {date} 送達', '取件門市：{city}中正門市'],
          ['可於訂單查詢頁面追蹤配送進度。'],
        ],
      ),
    ],
    'ja': [
      _t(
        [('つばめ便', 'info@tsubame-bin'), ('いろは通販', 'order@iroha-shop')],
        ['【発送のお知らせ】ご注文の商品を発送しました', 'お荷物お届け予定のお知らせ', '配達完了のお知らせ'],
        [
          ['{person} 様'],
          ['ご注文いただいた「{item}」を本日発送いたしました。', 'お荷物を {date} にお届け予定です。'],
          ['お問い合わせ伝票番号：{num12}'],
          ['お届け予定日：{date} 午前中', '配達状況は追跡ページでご確認いただけます。'],
        ],
      ),
    ],
    'es': [
      _t(
        [
          ('Envíos Rayo', 'seguimiento@enviosrayo'),
          ('Tienda Sol', 'pedidos@tiendasol'),
        ],
        [
          'Tu pedido ha sido enviado',
          'Tu paquete llega hoy',
          'Actualización del envío {num12}',
        ],
        [
          ['Hola {person}:'],
          [
            'Tu pedido de {item} ya está en camino.',
            'Tu paquete está en reparto.',
          ],
          ['Número de seguimiento: {num12}'],
          [
            'Entrega prevista: {date}',
            'El repartidor llegará entre las {time} y las {time2}.',
          ],
          ['Sigue tu envío desde la app.'],
        ],
      ),
    ],
    'ms': [
      _t(
        [
          ('PosLaju Kilat', 'notifikasi@poskilat'),
          ('KedaiRaya', 'pesanan@kedairaya'),
        ],
        [
          'Pesanan anda telah dihantar',
          'Bungkusan anda dalam penghantaran',
          'Kemas kini penghantaran {num12}',
        ],
        [
          ['Hai {person},'],
          [
            'Pesanan {item} anda telah dihantar.',
            'Bungkusan anda akan tiba hari ini.',
          ],
          ['No. penjejakan: {num12}'],
          [
            'Anggaran tiba: {date}',
            'Kurier akan tiba antara {time} dan {time2}.',
          ],
          ['Jejak bungkusan anda dalam aplikasi.'],
        ],
      ),
    ],
  },
  MailClass.subscription: {
    'zh-Hans': [
      _t(
        [
          ('影视会员', 'vip@yingshi-plus'),
          ('云盘服务', 'billing@yunpan-cloud'),
          ('宽带营业厅', 'bill@kuandai-tel'),
        ],
        ['会员续费成功', '您的月度账单已生成', '自动续费扣款通知'],
        [
          ['尊敬的用户：'],
          ['您的会员已自动续费，扣款 {amount}。', '您本月的账单金额为 {amount}。'],
          ['套餐：年度会员', '套餐：家庭版 2TB', '宽带 300M 包月'],
          ['下次扣款日期：{date}', '请于 {date} 前缴费。'],
          ['如需取消自动续费，请在"账户设置"中操作。'],
        ],
      ),
    ],
    'zh-Hant': [
      _t(
        [
          ('音樂串流', 'billing@yinyue-stream'),
          ('電信帳單中心', 'ebill@dianxin-tw'),
          ('雲端相簿', 'pay@cloud-photo'),
        ],
        ['您的訂閱已續訂', '本期電子帳單通知', '付款收據'],
        [
          ['親愛的會員您好，'],
          ['您的方案已自動續訂，扣款 {amount}。', '本期帳單金額 {amount}。'],
          ['方案：月租型', '方案：雙人方案', '月租 599 吃到飽'],
          ['下次續訂日 {date}', '繳費期限 {date}'],
          ['若要取消訂閱，請至帳戶設定。'],
        ],
      ),
    ],
    'ja': [
      _t(
        [
          ('みらい動画', 'billing@mirai-douga'),
          ('ひかり回線', 'seikyu@hikari-net'),
          ('クラウド文庫', 'support@cloud-bunko'),
        ],
        ['【ご請求】{month}分のご利用料金', '月額プラン更新のお知らせ', 'お支払い完了のお知らせ（領収書）'],
        [
          ['いつもご利用いただきありがとうございます。'],
          ['{month}分のご請求金額は {amount} です。', 'プランが自動更新されました。お支払い金額 {amount}'],
          ['ご契約プラン：スタンダード（月額）', 'ご契約プラン：年額プラン'],
          ['次回更新日：{date}', 'お引き落とし予定日：{date}'],
          ['解約はマイページからいつでも可能です。'],
        ],
      ),
    ],
    'es': [
      _t(
        [
          ('Cine Plus', 'facturacion@cineplus'),
          ('Telefónica Norte', 'factura@telnorte'),
          ('NubeDisco', 'pagos@nubedisco'),
        ],
        [
          'Tu suscripción se ha renovado',
          'Tu factura de {month} ya está disponible',
          'Recibo de pago',
        ],
        [
          ['Hola {person}:'],
          [
            'Hemos renovado tu suscripción por {amount}.',
            'El importe de tu factura es {amount}.',
          ],
          [
            'Plan: Premium mensual',
            'Tarifa: Fibra 600 Mb + móvil',
            'Plan anual 2 TB',
          ],
          ['Próxima renovación: {date}', 'Se cargará en tu cuenta el {date}.'],
          ['Puedes cancelar la renovación automática en tu cuenta.'],
        ],
      ),
    ],
    'ms': [
      _t(
        [
          ('StrimKita', 'bil@strimkita'),
          ('Telekom Jalur', 'ebil@teljalur'),
          ('AwanSimpan', 'bayaran@awansimpan'),
        ],
        [
          'Langganan anda telah diperbaharui',
          'Bil bulanan anda untuk {month}',
          'Resit pembayaran',
        ],
        [
          ['Kepada pelanggan yang dihargai,'],
          [
            'Langganan anda telah diperbaharui secara automatik: {amount}.',
            'Jumlah bil anda ialah {amount}.',
          ],
          ['Pelan: Premium bulanan', 'Pelan: Gentian 300Mbps'],
          ['Pembaharuan seterusnya: {date}', 'Tarikh akhir bayaran: {date}'],
          ['Batalkan langganan bila-bila masa dalam tetapan akaun.'],
        ],
      ),
    ],
  },
  MailClass.account: {
    'zh-Hans': [
      _t(
        [
          ('账号中心', 'no-reply@zhanghao-center'),
          ('安全助手', 'security@anquan-helper'),
        ],
        ['您的验证码', '新设备登录提醒', '重置密码'],
        [
          ['您好，'],
          [
            '您的验证码是 {code6}，10分钟内有效。',
            '您的账号于 {date} {time} 在新设备上登录。',
            '我们收到了重置密码的请求。',
          ],
          ['请勿将验证码告诉他人。', '如非本人操作，请立即修改密码。', '点击下方链接设置新密码，链接24小时内有效。'],
        ],
      ),
    ],
    'zh-Hant': [
      _t(
        [('會員中心', 'no-reply@member-center'), ('帳號安全', 'security@account-safe')],
        ['驗證您的電子郵件', '登入通知', '密碼重設申請'],
        [
          ['您好，'],
          ['您的驗證碼為 {code6}，請於 10 分鐘內輸入。', '您的帳號剛剛在新的裝置登入。', '請點選下方連結以重設密碼。'],
          ['若非您本人操作，請立即變更密碼。', '此連結將於 1 小時後失效。'],
        ],
      ),
    ],
    'ja': [
      _t(
        [
          ('アカウントサポート', 'no-reply@account-support'),
          ('セキュリティ通知', 'security@anshin-id'),
        ],
        ['【重要】パスワード再設定のご案内', 'ログインのお知らせ', '確認コードのお知らせ'],
        [
          ['{person} 様'],
          ['パスワード再設定のリクエストを受け付けました。', '新しい端末からのログインがありました。', '確認コード：{code6}'],
          [
            '下記のURLから新しいパスワードを設定してください。',
            'お心当たりがない場合はパスワードを変更してください。',
            'このコードの有効期限は10分です。',
          ],
        ],
      ),
    ],
    'es': [
      _t(
        [
          ('Cuenta Segura', 'no-responder@cuentasegura'),
          ('Soporte Mi Cuenta', 'seguridad@micuenta'),
        ],
        [
          'Restablece tu contraseña',
          'Nuevo inicio de sesión en tu cuenta',
          'Tu código de verificación',
        ],
        [
          ['Hola {person}:'],
          [
            'Hemos recibido una solicitud para restablecer tu contraseña.',
            'Se ha iniciado sesión en tu cuenta desde un dispositivo nuevo.',
            'Tu código de verificación es {code6}.',
          ],
          [
            'Si no has sido tú, cambia tu contraseña de inmediato.',
            'El enlace caduca en 30 minutos.',
          ],
        ],
      ),
    ],
    'ms': [
      _t(
        [
          ('Pusat Akaun', 'tidak-balas@pusatakaun'),
          ('Keselamatan Akaun', 'keselamatan@akaunku'),
        ],
        [
          'Tetapkan semula kata laluan anda',
          'Log masuk baharu dikesan',
          'Kod pengesahan anda',
        ],
        [
          ['Hai {person},'],
          [
            'Kami menerima permintaan untuk menetapkan semula kata laluan anda.',
            'Akaun anda telah dilog masuk dari peranti baharu.',
            'Kod pengesahan anda ialah {code6}.',
          ],
          [
            'Jika ini bukan anda, tukar kata laluan dengan segera.',
            'Pautan ini tamat tempoh dalam 30 minit.',
          ],
        ],
      ),
    ],
  },
  MailClass.appointment: {
    'zh-Hans': [
      _t(
        [
          ('康宁门诊', 'yuyue@kangning-clinic'),
          ('丝发造型', 'booking@sifa-salon'),
          ('汽车保养中心', 'service@baoyang-auto'),
        ],
        ['预约成功提醒', '您的预约时间：{date} {time}', '就诊提醒'],
        [
          ['{person}，您好：'],
          [
            '您已成功预约 {date} {time} 的门诊。',
            '您预约的理发服务时间为 {date} {time}。',
            '您的车辆保养预约已确认：{date} {time}。',
          ],
          ['医生：王医生（内科）', '发型师：小林', '地点：{city}路 88号', ''],
          ['如需改期请提前一天联系我们。'],
        ],
      ),
    ],
    'zh-Hant': [
      _t(
        [
          ('安心牙醫', 'booking@anxin-dental'),
          ('美髮工作室', 'reserve@meifa-studio'),
          ('健康診所', 'clinic@jiankang-clinic'),
        ],
        ['預約確認通知', '回診提醒：{date}', '您的預約已完成'],
        [
          ['{person} 您好，'],
          ['您預約的看診時間為 {date} {time}。', '您的剪髮預約：{date} {time}。'],
          ['醫師：陳醫師', '設計師：Amy', ''],
          ['請提前 10 分鐘報到，如需取消請來電。'],
        ],
      ),
    ],
    'ja': [
      _t(
        [
          ('さくら歯科クリニック', 'yoyaku@sakura-shika'),
          ('ヘアサロン彩', 'reserve@salon-aya'),
          ('整体院いやし', 'info@iyashi-seitai'),
        ],
        ['ご予約確認のお知らせ', '【リマインド】明日のご予約', '{date} {time} ご予約内容'],
        [
          ['{person} 様'],
          ['{date} {time} のご予約を承りました。', '明日 {time} のご予約のお知らせです。'],
          ['担当：山本', 'メニュー：カット＋カラー', '診療内容：定期検診', ''],
          ['ご変更・キャンセルは前日までにご連絡ください。'],
        ],
      ),
    ],
    'es': [
      _t(
        [
          ('Clínica Salud Plus', 'citas@saludplus'),
          ('Peluquería Estilo', 'reservas@estilo-pelu'),
          ('Taller Mecánico Ruedas', 'citas@ruedas-taller'),
        ],
        [
          'Confirmación de tu cita',
          'Recordatorio: cita el {date}',
          'Tu cita está reservada',
        ],
        [
          ['Hola {person}:'],
          [
            'Tu cita está confirmada para el {date} a las {time}.',
            'Te recordamos tu cita de mañana a las {time}.',
          ],
          [
            'Profesional: Dra. Ruiz',
            'Servicio: corte y peinado',
            'Revisión del vehículo',
            '',
          ],
          ['Si necesitas cambiarla, avísanos con 24 horas de antelación.'],
        ],
      ),
    ],
    'ms': [
      _t(
        [
          ('Klinik Sihat Sentiasa', 'temujanji@kliniksihat'),
          ('Salun Rambut Ayu', 'tempahan@salunayu'),
          ('Bengkel Servis Cekap', 'servis@bengkelcekap'),
        ],
        [
          'Pengesahan temu janji anda',
          'Peringatan temu janji: {date}',
          'Temu janji anda telah ditempah',
        ],
        [
          ['Hai {person},'],
          [
            'Temu janji anda pada {date}, jam {time} telah disahkan.',
            'Ini peringatan untuk temu janji anda esok jam {time}.',
          ],
          [
            'Doktor: Dr. Lim',
            'Perkhidmatan: potong rambut',
            'Servis kereta berkala',
            '',
          ],
          ['Sila hubungi kami 24 jam lebih awal untuk menukar masa.'],
        ],
      ),
    ],
  },
  MailClass.marketing: {
    'zh-Hans': [
      _t(
        [
          ('云程航空', 'promo@yuncheng-air'),
          ('趣游旅行', 'deals@quyou-travel'),
          ('好物商城', 'sale@haowu-mall'),
        ],
        ['限时特惠：{city}往返机票低至 {amount}', '周末出游，酒店5折起！', '双十二大促，全场满减'],
        [
          ['亲爱的会员：'],
          [
            '{city}出发，机票特价 {amount} 起，立即抢购！',
            '精选酒店低至5折，名额有限。',
            '全场满300减50，爆款{item}低至 {amount}。',
          ],
          ['活动时间：即日起至{date}', '优惠券已发放到您的账户。'],
          ['点击立即预订', ''],
        ],
        bulk: true,
      ),
    ],
    'zh-Hant': [
      _t(
        [
          ('星島航空', 'news@xingdao-air'),
          ('樂遊旅行社', 'promo@leyou-travel'),
          ('好買網', 'edm@haomai-shop'),
        ],
        ['限時優惠！飛{city2}來回 {amount} 起', '春季住宿 7 折優惠', '會員獨享折扣碼'],
        [
          ['親愛的會員您好，'],
          [
            '{city} 出發來回機票 {amount} 起，數量有限！',
            '指定飯店住宿 7 折，立即預訂。',
            '輸入折扣碼 SAVE10 享九折。',
          ],
          ['優惠期間至 {date} 止。'],
          ['立即搶購', ''],
        ],
        bulk: true,
      ),
    ],
    'ja': [
      _t(
        [
          ('あおぞらエア', 'news@aozora-air'),
          ('たびまるツアー', 'campaign@tabimaru'),
          ('いろは通販', 'mail@iroha-shop'),
        ],
        ['【期間限定】{city2}行き航空券セール開催中', '温泉旅館が最大40%OFF', '会員様限定クーポンをお届け'],
        [
          ['いつもご利用ありがとうございます。'],
          [
            '{city2}行きが片道 {amount} から！',
            '人気の温泉宿が最大40%OFF。',
            '{item}が今だけ {amount}。',
          ],
          ['キャンペーン期間：{date}まで'],
          ['今すぐ予約する', '配信停止はこちら'],
        ],
        bulk: true,
      ),
    ],
    'es': [
      _t(
        [
          ('Aerolíneas Brisa', 'ofertas@brisa-air'),
          ('Viajes Horizonte', 'promo@viajeshorizonte'),
          ('Tienda Sol', 'novedades@tiendasol'),
        ],
        [
          '¡Vuela a {city2} desde {amount}!',
          'Escapadas de fin de semana con hasta un 40% de descuento',
          'Rebajas: solo este fin de semana',
        ],
        [
          ['Hola {person}:'],
          [
            'Billetes a {city2} desde {amount}. ¡Plazas limitadas!',
            'Hoteles con hasta un 40% de descuento.',
            '{item} por solo {amount}.',
          ],
          ['Oferta válida hasta el {date}.'],
          ['Reserva ahora', 'Darse de baja'],
        ],
        bulk: true,
      ),
    ],
    'ms': [
      _t(
        [
          ('Awan Biru Airways', 'promosi@awanbiru-air'),
          ('Cuti Ceria Travel', 'tawaran@cuticeria'),
          ('KedaiRaya', 'jualan@kedairaya'),
        ],
        [
          'Tambang istimewa ke {city2} serendah {amount}',
          'Diskaun hotel sehingga 40%',
          'Jualan mega hujung minggu',
        ],
        [
          ['Hai {person},'],
          [
            'Terbang ke {city2} serendah {amount}! Tempat terhad.',
            'Nikmati diskaun hotel sehingga 40%.',
            '{item} kini hanya {amount}.',
          ],
          ['Tawaran sah sehingga {date}.'],
          ['Tempah sekarang', 'Berhenti melanggan'],
        ],
        bulk: true,
      ),
    ],
  },
  MailClass.none: {
    'zh-Hans': [
      _t(
        [('李娜', 'lina'), ('张伟', 'zhangwei'), ('读书周刊', 'weekly@dushu-zhoukan')],
        ['周末一起去爬山吗？', '会议纪要', '本周好书推荐'],
        [
          ['嗨，', '各位好，'],
          ['这周六天气不错，要不要一起去香山？', '附件是今天会议的纪要，请查收。', '本期为大家推荐三本好书。'],
          ['有问题随时找我。', '下周三之前给我反馈就好。', ''],
          ['谢谢！', '祝好'],
        ],
      ),
    ],
    'zh-Hant': [
      _t(
        [('陳怡君', 'yijun'), ('林志明', 'zhiming'), ('科技週報', 'news@keji-weekly')],
        ['回覆：週五聚餐', '專案進度更新', '本週科技新聞'],
        [
          ['嗨，', '大家好，'],
          ['週五晚上七點在老地方見！', '這週專案進度如附件，請參考。', '本週精選科技新聞整理如下。'],
          ['有任何問題再跟我說。', ''],
          ['謝謝', '祝 順心'],
        ],
      ),
    ],
    'ja': [
      _t(
        [
          ('鈴木 花子', 'hanako'),
          ('高橋 誠', 'makoto'),
          ('まちの広報', 'kouhou@machi-news'),
        ],
        ['来週の打ち合わせについて', 'Re: 写真送ります', '今月の地域だより'],
        [
          ['お疲れさまです。', 'こんにちは。'],
          ['来週火曜日の打ち合わせ、14時からでいかがでしょうか。', '先日の写真を共有します。', '今月の地域イベントをお知らせします。'],
          ['よろしくお願いします。', 'また連絡します。'],
        ],
      ),
    ],
    'es': [
      _t(
        [
          ('Lucía García', 'lucia'),
          ('Javier Martín', 'javier'),
          ('Boletín Cultural', 'boletin@cultura-hoy'),
        ],
        [
          '¿Quedamos el sábado?',
          'Re: notas de la reunión',
          'Novedades de esta semana',
        ],
        [
          ['Hola,', 'Buenas,'],
          [
            '¿Te apetece ir al cine el sábado por la tarde?',
            'Te paso las notas de la reunión de hoy.',
            'Estas son las novedades culturales de la semana.',
          ],
          ['Avísame cuando puedas.', ''],
          ['Un abrazo', 'Saludos'],
        ],
      ),
    ],
    'ms': [
      _t(
        [
          ('Nurul Aina', 'nurul'),
          ('Ahmad Faizal', 'faizal'),
          ('Berita Komuniti', 'berita@komuniti-kita'),
        ],
        [
          'Jom makan malam Jumaat ini?',
          'Re: minit mesyuarat',
          'Berita minggu ini',
        ],
        [
          ['Hai,', 'Salam semua,'],
          [
            'Jumaat ini kita makan di restoran biasa, boleh?',
            'Berikut minit mesyuarat semalam.',
            'Ini berita komuniti untuk minggu ini.',
          ],
          ['Beritahu saya nanti.', ''],
          ['Terima kasih', 'Salam'],
        ],
      ),
    ],
  },
};

const _shows = [
  '城市之夜音乐会', 'Nocturne', '冬の星座', 'Danza del Sol', 'Irama Malam', //
  '光影交響曲', 'Ritmo Latino', '春の朗読会', 'Simfoni Pelangi', //
];
const _restaurants = [
  '江南小馆', '鼎泰食堂', 'すし匠', 'La Taberna del Mar', 'Restoran Nasi Kandar Aman', //
  '和風ダイニング凪', 'Casa Pepe', '海鮮樓', 'Warung Pak Din', //
];
const _flightPrefixes = ['YC', 'HO', 'XN', 'AZ', 'MN', 'BR', 'VS', 'AB', 'LG'];

String _fill(Rng r, String text, _Pack p, Map<String, String> fixed) =>
    text.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) {
      final key = m[1]!;
      if (fixed[key] case final v?) return v;
      return switch (key) {
        'num1' => '${r.between(2, 8)}',
        'num2' => '${r.between(1, 30)}',
        'num6' => digits(r, 6),
        'num8' => digits(r, 8),
        'num10' => digits(r, 10),
        'num12' => digits(r, 12),
        'num13' => '${digits(r, 3)}-${digits(r, 10)}',
        'code6' => digits(r, 6),
        'seat' =>
          '${r.between(1, 40)}${r.pick(['A', 'B', 'C', 'D', 'F', 'K'])}',
        'item' => r.pick(p.items),
        _ => m[0]!,
      };
    });

/// One email of [label] in [lang] from template [t].
SynthMail _make(Rng r, MailClass label, String lang, _T t) {
  final p = _packs[lang]!;
  final (name, local) = r.pick(t.senders);
  final day = someDay(r);
  final city = r.pick(p.cities);
  var city2 = r.pick(p.cities);
  if (city2 == city) {
    city2 = p.cities[(p.cities.indexOf(city) + 1) % p.cities.length];
  }
  final h = r.between(6, 21);
  final fixed = {
    'person': r.pick(p.people),
    'co': name,
    'city': city,
    'city2': city2,
    'date': p.date(r, day),
    'date2': p.date(r, day.add(Duration(days: r.between(1, 6)))),
    'time': '${two(h)}:${two(r.below(12) * 5)}',
    'time2': '${two((h + r.between(1, 3)) % 24)}:${two(r.below(12) * 5)}',
    'amount': p.money(r, price(r, 12, 900)),
    'ref': pnr(r),
    'flight': '${r.pick(_flightPrefixes)}${r.between(100, 9899)}',
    'train': '${r.pick(['G', 'D', 'C', ''])}${r.between(11, 999)}',
    'carriage': '${r.between(1, 16)}',
    'nights': '${r.between(1, 5)}',
    'show': r.pick(_shows),
    'restaurant': r.pick(_restaurants),
    'month': '${day.month}',
  };
  String f(String s) => _fill(r, s, p, fixed);
  final lines = <String>[
    for (final choices in t.lines)
      if (r.chance(0.92))
        if (f(r.pick(choices)) case final line when line.isNotEmpty) line,
  ];
  final address = local.contains('@')
      ? '${local.split('@').first}@${local.split('@').last}.${p.tld}'
      : '$local@mail.${p.tld}';
  return synth(
    label,
    Sender(name, address),
    f(r.pick(t.subjects)),
    finish(r, lines, marketing: label == MailClass.marketing),
    bulk: t.bulk,
  );
}

/// The languages written here.
const multilingualLanguages = ['zh-Hans', 'zh-Hant', 'ja', 'es', 'ms'];

/// About [perLanguage] emails of every class in each language, made up.
/// Deterministic for [seed].
List<SynthMail> multilingualMail({
  int seed = trainingSeed ^ 0x5eed,
  int perLanguage = 24,
}) {
  final r = Rng(seed);
  final out = <SynthMail>[];
  for (final c in MailClass.values) {
    final byLang = _templates[c];
    if (byLang == null) continue;
    for (final lang in multilingualLanguages) {
      final templates = byLang[lang] ?? const [];
      for (var i = 0; i < perLanguage && templates.isNotEmpty; i++) {
        final m = _make(r, c, lang, templates[i % templates.length]);
        out.add(SynthMail(m.label, m.sample, template: 'ml-$lang-${c.name}'));
      }
    }
  }
  return out;
}
