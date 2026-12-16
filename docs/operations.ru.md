# Эксплуатация

[English](operations.md) | Русский

Все команды запускаются от root (`sudo dpistack ...`). `dpistack` без аргументов открывает меню управления; `dpistack help` печатает команды по задачам.

## Справка

- `dpistack help` команды по задачам и коды выхода; `dpistack help --all` плоский справочник со всеми параметрами; `dpistack help settings` что выбрать из `settings set`, `reconfigure` и `config write`; `dpistack help ids` имена компонентов и конфигов.
- `dpistack <команда> --help` строки одной команды, например `dpistack rules-find --help`. Ничего не запускается.
- Для команд с дефисом работает запись из двух слов: `rules update` это `rules-update`, `config read` это `config-read`, `mode confirm` это `mode-confirm`. Имена с дефисом остаются.
- Tab дополняет команды, компоненты и имена конфигов, если в оболочке есть bash completion (установщик кладёт файл в `/etc/bash_completion.d/dpistack`; новый сеанс оболочки его подхватит).
- Опечатка в команде печатает строку «возможно, вы имели в виду» перед справкой.

## Состояние и управление

| Команда | Действие |
| --- | --- |
| `dpistack status [--json]` | состояние компонентов; без `--json` ещё и сверка каждого шага установки с конфигурацией |
| `dpistack start\|stop\|restart <компонент>` | управление компонентом |
| `dpistack reload suricata` | перечитать правила без остановки |
| `dpistack logs <компонент> [-n N] [--follow]` | журнал компонента, N до 1000 |
| `dpistack health [--json]` | один прогон watchdog |
| `dpistack test bittorrent\|https\|all [--json]` | проверочные тесты |
| `dpistack test capture [--json]` | видит ли сенсор трафик других узлов или только свой (за последние 15 минут) |
| `dpistack diag` | отчёт для разбора проблем: платформа, версии, конфигурация без секретов, службы, журналы |
| `dpistack version` | версия набора |

Компоненты: `suricata`, `evebox`, `ntopng`, `redis`, `victoriametrics`, `prometheus`, `node_exporter`, `grafana`, `panel`, `watch`, `rules`. Хранилище, `node_exporter` и `grafana` существуют, только когда выбраны. Компоненты в Docker управляются теми же командами.

## Настройки

| Команда | Действие |
| --- | --- |
| `dpistack settings list [--json]` | все параметры с текущими значениями; секреты показываются как `(set)` или `(not set)` |
| `dpistack settings check KEY=VALUE...` | проверка без записи: ошибки, вес изменения, занятые порты (JSON) |
| `dpistack settings set [--apply\|--apply-heavy] [--confirm-access] KEY=VALUE...` | записать и применить |
| `dpistack settings secret KEY` | записать секрет (значение со stdin) |
| `dpistack settings job` | ход тяжёлого применения (JSON) |

Пары `KEY=VALUE` можно передать аргументами или построчно через stdin (так делает панель: значения вроде фильтра BPF содержат символы, которые проверка аргументов не пропускает; правила схемы проверяют их в любом случае). Без `--apply` изменение только записывается. Лёгкое изменение с `--apply` применяется сразу; тяжёлое требует `--apply-heavy` и идёт отдельной задачей `dpistack-apply`, за которой следит `settings job`. Смена `ACCESS_MODE` на расширяющий доступ требует `--confirm-access`. Занятый порт отклоняется с указанием процесса и свободного порта.

`dpistack reconfigure --light [--dry-run]` применяет текущий `dpistack.conf` без вопросов и только для лёгких изменений; тяжёлые завершаются кодом 3.

## Конфигурационные файлы

```
dpistack config-read suricata.yaml
dpistack config-write suricata.yaml --check < новый.yaml     # только проверка
dpistack config-write suricata.yaml --apply < новый.yaml     # проверка, резервная копия, применение
dpistack config-revert suricata.yaml                          # вернуть последнюю копию
```

Имена: `suricata.yaml`, `evebox.yaml`, `ntopng.conf`, `dpistack.conf`, `local.rules`, `enable.conf`, `disable.conf`, `modify.conf`, `drop.conf`. Файл, правленный вручную, установщик не перезаписывает без `--force`. Отрисованный `suricata.yaml` проверяется командой `suricata -T` до записи, а ключ `suricata-version` в нём соответствует серии установленной Suricata.

## Правила

```
dpistack rules-update                         # suricata-update с откатом, если suricata -T отклонил набор
dpistack rules-sources list [--enabled]       # enable|disable|add-url|remove <имя>
dpistack rules-group enable|disable|drop|alert <группа>
dpistack rules-sid enable|disable|drop|alert <sid>
dpistack rules-search <запрос>                # до 50 правил по sid или тексту
```

**Блокировка.** `rules-sid drop <sid>` и `rules-group drop <группа>` заставляют правило или группу блокировать (drop) вместо оповещения (`alert` возвращает обратно); они правят `drop.conf`. Хост или сеть блокируется командой `dpistack ips block add <адрес[/префикс]> [--days N] [--note ТЕКСТ]` и разрешается командой `dpistack ips allow add ...`; `list`, `remove <адрес|sid>` и `prune` работают с каждым списком. Правило drop только оповещает, пока Suricata в режиме IDS (`dpistack mode ips`). Разрешённый адрес не блокируется никогда, даже блокировкой всей сети.

Таймер обновления правил включается ключом `RULES_UPDATE`, расписание задаёт `RULES_UPDATE_CALENDAR`.

## Интерфейсы захвата

```
dpistack iface list
dpistack iface add eth1
dpistack iface remove eth1       # последний интерфейс удалить нельзя
```

## Режим IPS

По умолчанию Suricata работает как IDS: смотрит трафик и ничего не блокирует. `dpistack mode ips` переводит её в IPS: через NFQUEUE (`IPS_METHOD=nfq`, правила в отдельной цепочке `DPISTACK`, которая восстанавливается при загрузке) или парами интерфейсов (`afpacket`). Правила идут с `--queue-bypass`, поэтому остановка Suricata не отрезает сеть. Переключение нужно подтвердить командой `dpistack mode-confirm` за 120 секунд (`--confirm-timeout`, от 10 до 3600): иначе режим сам вернётся в IDS и правила уберутся. `dpistack mode status [--json]` показывает режим, метод и обратный отсчёт. Чужие цепочки и правила не меняются; блокируют трафик ваши правила с действием `drop` (`drop.conf`), сами они не создаются.

## Watchdog и оповещения

Таймер `dpistack-watch` раз в `WATCH_INTERVAL_SEC` проверяет службы, порты, свежесть `eve.json`, потери пакетов, место на диске и возраст правил (пороги `WATCH_*`). Упавший компонент перезапускается не чаще трёх раз в час (`WATCH_AUTORESTART`). Оповещения идут в каналы `ALERT_CHANNELS`: `panel`, `log`, `tg` (Telegram), `mail`, `webhook` (JSON, Slack, Discord или ntfy) и `syslog`. Токен Telegram, адрес SMTP и адрес вебхука хранятся как секреты. При `DETECT_NOTIFY=yes` сторож также отправляет срабатывания Suricata важности `DETECT_NOTIFY_SEVERITY` и выше: раз в `DETECT_NOTIFY_DEDUP_MIN` минут на пару сигнатура и адреса и не больше `DETECT_NOTIFY_MAX_PER_HOUR` в час; то, что удержал лимит, объявляется одним сообщением.

## GeoIP

Панель и команды могут показывать страну, город и сеть (автономную систему) адреса. Базы для этого — файлы на этом хосте, поэтому ни один адрес никуда не отправляется для поиска, и вводить ничего не нужно: источник по умолчанию, DB-IP Lite, не требует ни учётной записи, ни ключа.

`dpistack geoip status [--json]` показывает, какие базы есть на этом хосте, из какого источника каждая, сколько им дней и что сказало последнее обновление. `dpistack geoip update` скачивает их, проверяет, что каждый файл — целая база формата MaxMind DB, и переключается на новый набор одним переименованием: читатель видит либо старые файлы, либо новые, а неудачная загрузка оставляет старые. Файлы лежат в `GEOIP_DIR` (`auto` — это `/var/lib/dpistack/geoip`) как `current/country.mmdb`, `city.mmdb` и `asn.mmdb`.

У каждой из трёх баз свой источник: `GEOIP_COUNTRY_SOURCE`, `GEOIP_CITY_SOURCE` и `GEOIP_ASN_SOURCE`.

| Источник | Что это | Учётная запись | Виды |
| --- | --- | --- | --- |
| `dbip` (по умолчанию) | DB-IP Lite, раз в месяц, CC BY 4.0 | не нужна | страна, город, сеть |
| `open` | IPtoASN через релизы ip-location-db, общественное достояние, ежедневно | не нужна | страна, сеть |
| `maxmind` | GeoLite2 | лицензионный ключ: `dpistack settings secret GEOIP_MAXMIND_KEY` | страна, город, сеть |
| `custom` | ваш адрес в `GEOIP_CUSTOM_URLS` | как требует тот сервер | любой |
| `off` | этот вид не хранится | | |

Собственная база подключается так: `GEOIP_CUSTOM_URLS=country=https://example.org/country.mmdb.gz,asn=https://example.org/asn.tar.gz` и источник `custom` для этих видов. Адрес может вести на обычный файл `.mmdb`, файл `.mmdb.gz` или архив `.tar.gz` с файлом `.mmdb` внутри, и он должен быть https. Лицензионный ключ нужен только для `maxmind`; он уходит на сервер загрузки по HTTPS и никогда не попадает ни в командную строку, ни в сообщение. `GEOIP=off` выключает возможность.

Базы скачиваются и обновляются сами. Установка и каждая перенастройка скачивают их, если их нет или если сменили источник (на хосте без сети будет только предупреждение), а таймер systemd `dpistack-geoip.timer` их обновляет (`GEOIP_UPDATE=on`, `GEOIP_UPDATE_CALENDAR=weekly` по умолчанию, со случайной задержкой до часа). `GEOIP_UPDATE=off` оставляет обновление команде `dpistack geoip update`. Проверка сторожа `geoip.age` предупреждает, когда базам 45 дней или последнее обновление не удалось, и становится критической на 90 днях.

Панель читает базы сама (`-geoip-dir`, его ставит установка при `GEOIP=on`) и отвечает на `GET /api/geoip?ip=a,b,c`: страна (код, который экран называет на языке пользователя), город и владелец сети, `private: true` для адреса, которого нет в интернете, а также возраст и источники баз. За раз спрашивают не больше 100 адресов, и ничего никуда не отправляется: каждый поиск — чтение локального файла. Набор баз, заменённый, пока панель работает, подхватывается за полминуты. Что экран показывает рядом с адресом — настройка: `GEOIP_SHOW` — значение по умолчанию для всей панели, а каждый пользователь может изменить его для себя.

Где панель это показывает: Overview (самые активные внешние адреса и последние оповещения), Events (строка под каждым событием с адресом вне этой сети) и список соединений в Traffic (столбец «Внешний конец»). На экране Components есть карточка «Базы GeoIP»: источник каждой базы, открыта ли она, возраст набора, последняя ошибка обновления и пометки, которых требуют источники; при `GEOIP=off` карточка скрыта. На карточке есть кнопка «Обновить сейчас»: она запускает `dpistack geoip update` (то же, что делает таймер; нужно право управлять компонентами). В History есть раздел «Страны»: самые активные адреса за день или неделю вне этой сети, сложенные по странам (watchdog хранит до 200 таких адресов в день при `HISTORY_ENABLE=yes`, отчёт называет 50 самых больших). Раздел показывается в режимах, где показывается страна. Для частного адреса экраны так и пишут и ничего не ищут.

Другие программы: после каждого обновления файлы также кладутся под именами `GeoLite2-Country.mmdb`, `GeoLite2-City.mmdb` и `GeoLite2-ASN.mmdb` в `/var/lib/GeoIP`, где их ищет ntopng (жёсткая ссылка, места не занимает; ntopng читает файлы при запуске, поэтому для нового набора его нужно перезапустить). Файл с таким именем, который эта команда не создавала (из пакета `ntopng-data` или от `geoipupdate`), никогда не заменяется; команда об этом сообщает. Для Suricata `geoip-database` в `suricata.yaml` указывает на файл стран, если Suricata собрана с GeoIP2 (`suricata --build-info`) и работает на хосте, и остаётся комментарием в остальных случаях; сборка из исходников добавляет `--enable-geoip` и `libmaxminddb`. Последняя строка `dpistack status` — `suricata_geoip`: `active`, `pending` (файл есть, выполните `dpistack reconfigure`, чтобы `suricata.yaml` его подхватил), `no-database`, `unsupported` (в этой Suricata нет GeoIP2), `container`, `absent` или `off`.

DB-IP Lite распространяется по лицензии CC BY 4.0: IP Geolocation by [DB-IP](https://db-ip.com). `dpistack geoip status` печатает уведомление, которого просят используемые источники.

## Метрики

См. раздел «Метрики» в [README.ru.md](../README.ru.md): эндпоинт `/metrics`, токен, готовая запись для `scrape_configs`, встроенное хранилище VictoriaMetrics или Prometheus.

## Стек метрик

Каждая часть выбирается отдельно: в быстрой установке, на экране «Настройки» или `dpistack settings set`:

| Часть | Ключ | Что делает |
| --- | --- | --- |
| хранилище | `METRICS_BACKEND=victoriametrics\|prometheus` | хранит `METRICS_RETENTION` данных и собирает `/metrics` панели |
| node_exporter | `NODE_EXPORTER_ENABLE=yes` | метрики хоста на порту 9100; в `scrape.yaml` хранилища добавляется задание `node` |
| Grafana | `GRAFANA_ENABLE=yes` | дашборды на порту 3030; при наличии хранилища оно настраивается источником данных по умолчанию; первый вход `admin`/`admin` |

`*_RUNTIME` выбирает хост или Docker для каждой части. Все они слушают там, где говорят `BIND_ADDR` и `ACCESS_MODE`; nginx ни одну не проксирует. Бинарники берутся из релизов проектов: node_exporter и хранилища с закреплённым sha256, Grafana с контрольной суммой, которую вендор публикует рядом с архивом. Выключение части останавливает её и оставляет данные.

## Резервные копии

Перед каждой записью конфигурации через `config-write` и `settings set` создаётся резервная копия; `config-revert` возвращает последнюю. Данные компонентов (правила, EveBox, ntopng, метрики) лежат в своих каталогах и удаляются только `uninstall --purge`.

### Архивы резервных копий

`sudo dpistack backup create` упаковывает конфигурацию в один `tar.gz` в `/var/lib/dpistack/archives/` (`--out FILE` пишет в другое место): `dpistack.conf`, `suricata.yaml`, `evebox.yaml`, `ntopng.conf`, `local.rules`, `enable.conf`, `disable.conf`, `modify.conf`, `drop.conf` и `users.json`, какие есть, с манифестом: версия программы и sha256 каждого файла. Журналов и `secrets.conf` в архиве нет: на новом хосте секреты вводятся заново. `uninstall` удаляет каталог состояния, поэтому копию архива уносите с хоста через `--out` или кнопку Download на экране Backups.

```
sudo dpistack backup list
sudo dpistack backup verify dpistack-backup-20261104T100000Z.tar.gz
sudo dpistack backup restore dpistack-backup-20261104T100000Z.tar.gz --dry-run
sudo dpistack backup restore dpistack-backup-20261104T100000Z.tar.gz
```

`verify` падает, если изменился байт файла или в архиве есть то, чего нет в манифесте. `restore` проверяет архив, сверяет `dpistack.conf` со схемой, файлы Suricata проверяет через `suricata -T` и только потом заменяет файлы; если любая проверка не прошла, ничего не меняется. Заменённые файлы остаются в `/var/lib/dpistack/backups/`. `--dry-run` показывает, что изменится (учётные записи из `users.json` не показываются). После восстановления выполните `sudo dpistack reconfigure`. Экран Backups (право `backup.manage`, по умолчанию только admin) делает то же, а восстановление там всегда сначала показывает разницу.
