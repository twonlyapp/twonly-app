import 'package:flutter_test/flutter_test.dart';
import 'package:twonly/src/visual/elements/my_icon.element.dart';

Finder findMyIcon(MyIcons icon) => find.byWidgetPredicate(
  (widget) => widget is MyIcon && widget.icon == icon,
  description: 'MyIcon($icon)',
);
