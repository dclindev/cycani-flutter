import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'data/api.dart';
import 'state/session.dart';
import 'theme.dart';

Session watchSession(BuildContext c) => c.watch<Session>();
Session readSession(BuildContext c) => c.read<Session>();
CycApi apiOf(BuildContext c) => c.read<Session>().api;
AppSettings settingsOf(BuildContext c) => c.read<AppSettings>();
AppSettings watchSettings(BuildContext c) => c.watch<AppSettings>();
