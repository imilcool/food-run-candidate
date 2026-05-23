# SOLUTION.md

## Оглавление

| Задание | Раздел |
|---------|--------|
| 1. Аудит репозитория | [Задание 1](#задание-1-аудит-репозитория) |
| 2. Рефакторинг `HttpClient` | [Задание 2](#задание-2-рефакторинг-httpclient) |
| 3. Архитектурный разбор `OrderController` | [Задание 3](#задание-3-архитектурный-разбор-ordercontroller) |

---

## Задание 1: Аудит репозитория

### `lib/network/http_client.dart`

**[Критично] Неверный диапазон статус-кода успеха**
`statusCode >= 200 && statusCode < 299` не включает 299. Правильно: `statusCode < 300`.

**[Критично] Непойманное исключение в обработчике ошибок**
В `postRequest` ошибочный ответ проходит через `jsonDecode(error)` без try-catch. Если сервер вернул не-JSON (HTML страница ошибки, пустой body), вылетает непойманный `FormatException`, который не оборачивается в `ClientErrorException`. Для `getRequest`, `patchRequest`, `deleteRequest` этого не происходит, поведение непоследовательное.

**[Серьёзно] Нет таймаута**
Ни один из четырёх методов не ограничивает время ожидания. Зависший сервер заблокирует UI на неопределённое время.

**[Серьёзно] Неполное покрытие сетевых исключений**
Ловится только `SocketException`. Не ловятся:
- `TimeoutException` (после добавления таймаута)
- `HandshakeException` (TLS-ошибки)
- `HttpException`

Все они должны попадать в `ConnectionException`.

**[Серьёзно] Дублирование кода**
Все четыре метода повторяют один и тот же шаблон: заголовки, try-catch, парсинг ответа, типизированные исключения. Примерно 60 строк копипасты умножить на 4 метода.

**[Умеренно] Параметр `token` нигде не передаётся**
`getRequest`, `patchRequest`, `deleteRequest` принимают `String? token`, но `apis.dart` его никогда не передаёт. Токен не попадает ни в один GET/PATCH/DELETE запрос. Авторизация работает только там, где `apis.dart` формирует заголовки вручную и вызывает `http.get/post` в обход `HttpClient`, что само по себе проблема.

**[Умеренно] Непоследовательные сигнатуры методов**
`getRequest` и `patchRequest` используют именованный параметр `url:`, а `postRequest` и `deleteRequest` берут url позиционно. Нет единого стиля.

**[Умеренно] `bool?` вместо `bool` с дефолтом**
`throwClientErrorText` и `throwServerErrorText` объявлены как `bool?`, что требует `?? false` при каждом использовании. Достаточно `bool throwClientErrorText = false`.

**[Умеренно] `response.body.isEmpty` вместо `response.bodyBytes.isEmpty`**
Проверяется строковый `body`, но декодирование идёт из `bodyBytes`. Лучше использовать один источник.

---

### `lib/network/apis.dart`

**[Серьёзно] Ответ `fetchCashback()` выбрасывается**
```dart
Future<void> fetchCashback() async {
  await _httpClient.getRequest(url: '$baseUrl/cashback/');
}
```
Возвращаемый тип `void`. Данные кешбека никуда не сохраняются. `ProfileController` вызывает метод и ничего не получает.

**[Серьёзно] Двойное декодирование в `checkMinPrice`**
```dart
final body = jsonDecode(response.body);
...
return jsonDecode(utf8.decode(response.bodyBytes))['message'] ...
```
Тело декодируется дважды. Достаточно `body['message']`.

**[Умеренно] Прямые вызовы `http.get/post` в обход `HttpClient`**
`setUserFirstName`, `deleteAccount`, `getWarningMessage`, `canOrder`, `checkMinPrice` вызывают `http` напрямую. Типизированные исключения для них не работают, ошибки либо обрабатываются по-разному, либо не обрабатываются вообще.

**[Умеренно] `deleteAccount` не проверяет ответ**
Метод отправляет запрос и игнорирует статус-код. Удаление может провалиться незаметно.

**[Умеренно] `Discount`, `ConfirmOrderResponse`, `ClosedRestaurantResponse` живут в файле контроллера**
`apis.dart` импортирует их через `show` из `order_controller.dart`. Сетевой слой зависит от контроллера, должно быть наоборот.

---

### `lib/controllers/order_controller.dart`

Подробный разбор в Задании 3. Здесь только дополнительные находки.

**[Критично] `_setLoader` игнорирует свой аргумент**
```dart
void _setLoader(bool value, BuildContext context) {
  update(['loader']); // value не используется
}
```
Поля `isLoading` нет. Загрузочный индикатор не может работать.

**[Критично] `orderItemListCopy` никогда не заполняется**
`_recoverCart` восстанавливает корзину из `orderItemListCopy`, но этот список нигде не присваивается. `_recoverCart` всегда очищает корзину вместо восстановления.

**[Критично] `_wsSubscription` объявлен, но не присваивается**
`StreamSubscription? _wsSubscription` отменяется в `onClose()`, но значение нигде не получает. Подписка на WsClient не сохраняется, её невозможно отменить.

**[Серьёзно] `print` в production-коде**
Строка 548: `print(Get.isRegistered<ActualOrderStatusController>());`

**[Серьёзно] `_requireAddress()` бросает исключение для самовывоза**
`confirmOrder` вызывает `_requireAddress()` без проверки типа доставки. Для pickup-заказа адрес не нужен, но пользователь получит «Укажите адрес заказа».

**[Умеренно] N+1 запросов в `_checkStopList`**
По одному `Api().fetchProduct()` на каждый товар в корзине. При 10 позициях это 10 последовательных HTTP-запросов прямо перед оформлением.

---

### `lib/controllers/menu_controller.dart`

Подробный разбор бага в Задании 3.

**[Серьёзно] Shadowing параметра в `fetchFilters`**
```dart
Future<void> fetchFilters(String shopCode) async {
  final shopCode = _currentShopCode(); // параметр перекрыт новой переменной
  await Api().fetchFilters(shopCode);
  update(['filters']);
}
```
Параметр `shopCode` бесполезен. Плюс результат `Api().fetchFilters()` выбрасывается, фильтры нигде не применяются.

**[Умеренно] `jumpToCategory` скроллит дважды в цикле**
```dart
for (int i = 0; i < 2; i++) {
  await menuScrollController.animateTo(idx * 300.0, ...);
}
```
Комментарий объясняет это как workaround для нестабильного скролла. Правильное исправление: `GlobalKey` для точного расчёта offset вместо захардкоженного `idx * 300.0`.

**[Умеренно] Позиция скролла захардкожена как `idx * 300.0`**
На разных устройствах и размерах шрифта скролл будет попадать мимо.

---

### `lib/main.dart`

**[Серьёзно] API-ключ аналитики в коде**
Строка 139: `await _initAnalytics('7f3a9b2e-4c81-4d7f-a3b2-9e1f0c8d5a72')`. Комментарий объясняет, что AppMetrica «не поддерживает `--dart-define`», но ключ всё равно не должен быть в git-истории.

**[Умеренно] Firebase инициализируется после DI и первых запросов**
`_initPushNotifications` вызывается последним в `_bootstrap()`. FCM-токен становится доступным только после первых запросов, при этом `confirmOrder` использует `getFirebaseToken()` как `device_id`. При первом запуске токена может не быть.

---

### `lib/network/ws_client.dart`

**[Умеренно] Двойной вызов `onDisconnected`**
`cancelOnError: false` плюс `_ch = null` в обоих обработчиках: ошибка устанавливает `_ch = null` и вызывает `onDisconnected`, но подписка продолжает жить. Затем срабатывает `onDone` с тем же эффектом.

**[Умеренно] Нет автоматического переподключения**
Отключение сигнализируется через `onDisconnected` callback, но логика переподключения на вызывающей стороне не реализована.

---

### `test/widget_test.dart`

**[Информационно] Тест не компилируется**
Единственный тест в проекте, автогенерированный smoke test с `MyApp`. Класс `MyApp` не существует. Других тестов нет.

---

## Задание 2: Рефакторинг `HttpClient`

Рефакторинг находится в файле: [`lib/network/http_client.dart`](lib/network/http_client.dart)

**Что изменено и почему:**

| Проблема | Было | Стало |
|----------|------|-------|
| Дублирование | ~240 строк, 4 метода с одинаковым телом | Единый `_execute` + `_handleResponse` |
| Таймаут | Отсутствует | `Duration(seconds: 30)`, константа `_timeout` |
| Диапазон 2xx | `< 299` (пропускает 299) | `< 300` |
| Сетевые исключения | Только `SocketException` | + `TimeoutException`, `HandshakeException` |
| `FormatException` в обработчике | Не ловился, падал при non-JSON ответе | `_tryDecodeJson` с fallback на null |
| Сигнатуры методов | Смешанные named/positional | Единый стиль |
| `bool?` параметры | `bool? throwClientErrorText` | `bool throwClientErrorText = false` |
| Логирование | `log(url)` в каждом методе отдельно | Один `log` в `_execute` |

---

## Задание 3: Архитектурный разбор `OrderController`

### 3.1 Проблемы

**[Критично] God Object**
978 строк, 8 разных ответственностей в одном классе: корзина, расчёт цен, промокоды, бонусы, loyalty-товары, комбо, оформление заказа, навигация на post-order экран, WebSocket, UI-диалоги, аналитика, персистентность. Любое изменение логики промокода затрагивает файл, где живёт логика корзины и оформления. Merge-конфликты при командной работе гарантированы.

---

**[Критично] `BuildContext` в контроллере**
`confirmOrder(BuildContext context)`, `decrementItem(BuildContext context, ...)`, `applyBonuses(BuildContext context)`, `incrementItem(BuildContext context, ...)`. Контроллер `permanent: true`, живёт дольше любого виджета. Если Future завершится после уничтожения виджета, обращение к stale context приведёт к крашу или race condition.

---

**[Критично] `_setLoader` не делает ничего**
```dart
void _setLoader(bool value, BuildContext context) {
  update(['loader']); // value игнорируется
}
```
Поля `isLoading` нет. Загрузочный индикатор при оформлении заказа сломан структурно.

---

**[Критично] `orderItemListCopy` никогда не заполняется**
```dart
Future<void> _recoverCart(BuildContext context) async {
  orderItemList.clear();
  orderItemList.addAll(orderItemListCopy); // всегда пустой список
  ...
}
```
`orderItemListCopy` нигде не присваивается. `_recoverCart` всегда очищает корзину вместо восстановления.

---

**[Серьёзно] `_wsSubscription` объявлен, но не присваивается**
```dart
StreamSubscription? _wsSubscription;
@override
void onClose() {
  _wsSubscription?.cancel(); // всегда null
}
```
WebSocket-подписка из `_openPostOrderScreen` не сохраняется нигде. Отменить её невозможно.

---

**[Серьёзно] `_requireAddress()` вызывается без проверки типа доставки**
```dart
Future<void> confirmOrder(BuildContext context) async {
  final address = _requireAddress(); // бросает AddressException если адреса нет
  ...
}
```
Для самовывоза адрес не нужен, но исключение бросается без проверки. Пользователь видит «Укажите адрес заказа» при оформлении pickup.

---

**[Серьёзно] Доменные типы внутри контроллера**
`Discount`, `DiscountType`, `SavedAddress`, `ClosedRestaurantResponse`, `ConfirmOrderResponse` определены в конце `order_controller.dart`. `apis.dart` импортирует их через `show` оттуда. Сетевой слой зависит от контроллера.

---

**[Умеренно] `print` в production**
Строка 548: `print(Get.isRegistered<ActualOrderStatusController>());`

---

**[Умеренно] N+1 в `_checkStopList`**
По одному запросу на каждый товар в корзине прямо перед оформлением заказа.

---

**[Умеренно] `ActualOrderStatusController`: пустая заглушка**
Конструктор принимает `wsClient`, `mapper`, `orderId`, `isPickup`, но ни одно поле не присваивается.

---

**[Умеренно] `_loyaltyDiscountFor` всегда возвращает 1.0**
```dart
double _loyaltyDiscountFor(int productId) {
  // TODO: получать через FavouriteProductController
  return 1.0;
}
```
Скидка для loyalty-товаров не применяется молча.

---

### 3.2 План рефакторинга

Принцип: каждый класс отвечает за одну вещь, зависимости явные через конструктор.

#### Новые классы

```
CartRepository
  Ответственность: персистентность корзины (save/load/clear)
  Зависит от: SharedPrefsController
  Методы: saveCart, loadCart, saveLoyaltyCart, loadLoyaltyCart, clearAll

CartController  (GetxController)
  Ответственность: состояние корзины, инкремент/декремент/добавление
  Зависит от: OrderService, CartRepository, SettingsController
  Поля: orderItemList, comboItemList, loyaltyItemList, cutleryCount, commentController
  Методы: addProductToCart, incrementItem, decrementItem, addLoyaltyProductToCart, clearCart

DiscountController  (GetxController)
  Ответственность: промокоды и бонусы
  Зависит от: CartController, Api
  Поля: activeDiscount, writtenOffBonuses, promoController, bonusController, discountSum
  Методы: applyPromo, removePromo, applyBonuses, removeBonuses, cancelDiscountAndCleanUp

OrderPricingService  (чистый класс, без GetX)
  Ответственность: расчёт итоговой цены заказа
  Зависит от: ничего
  Методы: computeTotalPrice(items, combos, discount, bonuses) -> OrderPrice

CheckoutController  (GetxController)
  Ответственность: оформление заказа, pre-flight валидация
  Зависит от: CartController, DiscountController, SettingsController,
              SharedPrefsController, PaymentCardsController, Api
  Методы: confirmOrder, _checkStopList, _requireAddress

ActualOrderStatusController  (GetxController, отдельный файл)
  Ответственность: real-time статус заказа
  Зависит от: WsClient, OrderStatusMapper
  Методы: connect, onStatusUpdate, onClose
```

---

#### Схема зависимостей

```
┌─────────────────────────────────────────────────────┐
│                     main.dart                       │
│  (DI registration, bootstrap)                       │
└────────────┬────────────────────────────────────────┘
             │ регистрирует
             ▼
┌────────────────────┐     ┌──────────────────────┐
│  SettingsController │     │ SharedPrefsController │
│  (root, no deps)   │     │  (root, no deps)      │
└────────────────────┘     └──────────────────────┘
             │                        │
             ▼                        ▼
┌─────────────────────────────────────────────────────┐
│                  CartRepository                     │
│  (зависит от SharedPrefsController)                 │
└─────────────────────────┬───────────────────────────┘
                          │
                          ▼
┌─────────────────────────────────────────────────────┐
│                   CartController                    │
│  зависит от: CartRepository, OrderService,          │
│              SettingsController                     │
└───────────────────┬─────────────────────────────────┘
                    │
          ┌─────────┴──────────┐
          ▼                    ▼
┌──────────────────┐   ┌───────────────────────────┐
│DiscountController│   │    CheckoutController      │
│  зависит от:     │   │  зависит от:               │
│  CartController  │   │  CartController            │
│  Api             │   │  DiscountController        │
└──────────────────┘   │  SettingsController        │
                       │  SharedPrefsController     │
                       │  PaymentCardsController    │
                       │  Api                       │
                       └───────────┬───────────────┘
                                   │ после confirmOrder
                                   ▼
                    ┌──────────────────────────────┐
                    │ ActualOrderStatusController  │
                    │  зависит от: WsClient        │
                    │              OrderStatusMapper│
                    └──────────────────────────────┘
```

#### Миграционный путь

Рефакторинг такого масштаба без тестов рискован. Предлагаю инкрементально:

1. Сначала написать тесты на текущий `OrderController` (хотя бы `_computeOrderPrice`, `addProductToCart`, `applyPromo`). Это зафиксирует текущее поведение как контракт перед любыми изменениями.
2. Выделить `CartRepository`: самый изолированный, без UI и бизнес-логики.
3. Выделить `OrderPricingService`: чистая функция, легко тестируется.
4. Выделить `DiscountController`.
5. Выделить `CheckoutController`, последний и самый сложный.
6. `OrderController` на время миграции может оставаться тонкой обёрткой, делегирующей вызовы новым классам.

---

### 3.3 Баг в `MenuController` при нестабильном соединении

**Файл:** `lib/controllers/menu_controller.dart`, метод `fetchAllCategoryProducts` (строки 135-165)

#### Описание

```dart
Future<void> fetchAllCategoryProducts(String shopCode, List<Category> categories) async {
  try {
    final proxyList = <ProductListForMenu>[];
    changeMenuLoadingStatus(true);

    for (int i = 0; i < categories.length; i++) {
      final products = await _fetchCategoryProducts(...);

      proxyList.add(...);
      allProductsList..clear()..addAll(proxyList);

      changeMenuLoadingStatus(false); // внутри цикла, после первой же категории
      update(['cats']);
      Get.find<OrderController>().refreshLeftovers();
    }
  } on Exception catch (_) {
    allProductsList.clear();
    changeMenuLoadingStatus(false);
  }
}
```

`changeMenuLoadingStatus(false)` вызывается внутри цикла, а не после него. Плюс:

```dart
Future<List<Product>> _fetchCategoryProducts(...) async {
  try {
    return await Api().fetchCategoryProducts(...);
  } on ClientErrorException catch (_) {
    return [];
  } on Exception catch (_) {
    return []; // любая ошибка сети = тихий пустой список
  }
}
```

Любая сетевая ошибка возвращает пустой список без исключения. Цикл продолжается, никто не узнаёт об ошибке.

#### Как воспроизвести

1. Открыть экран меню при медленном соединении (Network Link Conditioner на iOS или Developer Options на Android).
2. Дождаться загрузки первой категории.
3. Разорвать соединение или дождаться timeout.

#### Что видит пользователь

Спиннер исчезает после первой категории. Меню показывается как готовое: навигация по категориям работает, но большинство разделов пустые. Нет сообщения об ошибке, нет кнопки «Повторить». Пользователь не понимает, что меню загружено частично.

#### Исправление

```dart
Future<void> fetchAllCategoryProducts(String shopCode, List<Category> categories) async {
  changeMenuLoadingStatus(true);
  final proxyList = <ProductListForMenu>[];
  bool hadError = false;

  for (int i = 0; i < categories.length; i++) {
    if (_currentShopCode() != shopCode) return;

    final (products, ok) = await _fetchCategoryProductsSafe(shopCode, categories[i].id);
    if (!ok) hadError = true;

    proxyList.add(ProductListForMenu(shopCode, products, categories[i].id));
  }

  allProductsList
    ..clear()
    ..addAll(proxyList);

  changeMenuLoadingStatus(false); // после всех категорий
  update(['cats']);
  Get.find<OrderController>().refreshLeftovers();

  if (hadError) {
    // показать snackbar: «Часть меню не загрузилась. Потяните для обновления»
  }
}
```

Три изменения:
1. `changeMenuLoadingStatus(false)` вынесен после цикла.
2. Ошибки категорий сигнализируются пользователю, а не проглатываются.
3. Смена магазина проверяется в начале каждой итерации, старый цикл прерывается сразу.
