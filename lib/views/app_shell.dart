import 'package:flutter/material.dart';
import 'home_page.dart';
import 'feed_page.dart';
import 'profile_page.dart';
import 'settings_page.dart';
import 'widgets/app_navigation.dart';
import 'widgets/offline_banner.dart';

// The signed-in layout: four pages with bottom navigation or a side rail.
class AppShell extends StatefulWidget {
  final int feedRequest;

  const AppShell({super.key, this.feedRequest = 0});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late final PageController _controller;
  late int _index;

  @override
  void initState() {
    super.initState();

    // A newly opened shell can start directly on the feed.
    _index = widget.feedRequest > 0 ? 1 : 0;
    _controller = PageController(initialPage: _index);
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);

    // A new request also works when the user is already inside the app.
    if (widget.feedRequest != oldWidget.feedRequest && widget.feedRequest > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controller.hasClients) {
          _select(1);
        }
      });
    }
  }

  void _select(int index) {
    FocusScope.of(context).unfocus();
    _controller.jumpToPage(index);
    setState(() => _index = index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Use available width, so this also adapts when a phone rotates.
    final wide = MediaQuery.sizeOf(context).width >= 600;
    return Scaffold(
      appBar: AppBar(
        title: Text(['Home', 'Feed', 'My Profile', 'Settings'][_index]),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Text(
              'ALUMNI',
              style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Appears only while saved data is shown without a connection.
            const OfflineBanner(),
            Expanded(
              child: Row(
                children: [
                  if (wide)
                    AppNavigation(
                      wide: true,
                      selectedIndex: _index,
                      onSelected: _select,
                    ),
                  Expanded(
                    child: PageView(
                      controller: _controller,
                      onPageChanged: (index) => setState(() => _index = index),
                      children: [
                        HomePage(onSelected: _select),
                        const FeedPageView(),
                        ProfilePage(onEdit: () => _select(3)),
                        const SettingsPage(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: wide
          ? null
          : AppNavigation(
              wide: false,
              selectedIndex: _index,
              onSelected: _select,
            ),
    );
  }
}
