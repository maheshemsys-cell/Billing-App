
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/liquid_background.dart';
import '../../models/pos_product.dart';
import 'product_controller.dart';

class ProductMasterScreen extends StatefulWidget {
 const ProductMasterScreen({super.key});

 @override
 State<ProductMasterScreen> createState() =>
     _ProductMasterScreenState();
}

class _ProductMasterScreenState
    extends State<ProductMasterScreen> {
 final ProductController c = ProductController();

 final TextEditingController _searchController =
 TextEditingController();

 final ScrollController _scrollController =
 ScrollController();

 final FocusNode _searchFocus = FocusNode();

 String _query = '';

 bool _dialogOpen = false;

 ColorScheme get colors =>
     Theme.of(context).colorScheme;

 bool get isDark =>
     Theme.of(context).brightness == Brightness.dark;

 @override
 void initState() {
  super.initState();

  c.initialize();
 }

 @override
 void dispose() {
  _searchController.dispose();
  _scrollController.dispose();
  _searchFocus.dispose();

  c.dispose();

  super.dispose();
 }

 // ====================================================
 // SNACKBAR
 // ====================================================

 void _message(String message) {
  if (!mounted) return;

  ScaffoldMessenger.of(context)
   ..hideCurrentSnackBar()
   ..showSnackBar(
    SnackBar(
     content: Text(message),
     behavior: SnackBarBehavior.floating,
     shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
     ),
    ),
   );
 }

 // ====================================================
 // SEARCH
 // ====================================================

 void _onSearchChanged(String value) {
  setState(() {
   _query = value.trim();
  });

  if (_scrollController.hasClients) {
   _scrollController.jumpTo(0);
  }
 }

 void _clearSearch({
  bool requestFocus = true,
 }) {
  _searchController.clear();

  setState(() {
   _query = '';
  });

  if (_scrollController.hasClients) {
   _scrollController.jumpTo(0);
  }

  if (requestFocus) {
   _searchFocus.requestFocus();
  }
 }

 // ====================================================
 // ADD / EDIT PRODUCT
 // ====================================================

 Future<void> _edit([POSProduct? product]) async {
  if (_dialogOpen ||
      c.isBusy ||
      c.isSessionLocked) {
   return;
  }

  if (!c.canManageProducts) {
   _message(
    'Product management requires Online Mode.',
   );

   return;
  }

  if (product != null && !product.isSynced) {
   _message(
    'Server ItemId is missing. '
        'Please refresh the product list.',
   );

   return;
  }

  setState(() {
   _dialogOpen = true;
  });

  c.clearError();

  try {
   final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black54,
    builder: (_) => _ProductEditDialog(
     controller: c,
     product: product,
    ),
   );

   if (!mounted) return;

   if (result == true) {
    // Full list already refreshed by controller.
    // Reset search to display the complete list.

    _clearSearch(requestFocus: false);

    final warning = c.refreshWarning;

    if (warning != null) {
     _message(warning);
    } else {
     _message(
      product == null
          ? 'Product added successfully. List refreshed.'
          : 'Product updated successfully. List refreshed.',
     );
    }
   }
  } finally {
   if (mounted) {
    setState(() {
     _dialogOpen = false;
    });
   }
  }
 }

 // ====================================================
 // MANUAL REFRESH
 // ====================================================

 Future<void> _refreshProducts() async {
  if (!c.canRefreshProducts) return;

  final success = await c.refresh();

  if (!mounted) return;

  _message(
   success
       ? 'Product list refreshed successfully.'
       : c.error ?? 'Unable to refresh products.',
  );
 }

 // ====================================================
 // MAIN SCREEN
 // ====================================================

 @override
 Widget build(BuildContext context) {
  return Scaffold(
   backgroundColor: Colors.transparent,
   body: Stack(
    children: [
     const LiquidBackground(),

     SafeArea(
      child: Padding(
       padding: const EdgeInsets.fromLTRB(
        18, 18, 18, 12,
       ),
       child: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
         final products = c.search(_query);

         return Column(
          crossAxisAlignment:
          CrossAxisAlignment.start,
          children: [
           _buildHeader(),

           const SizedBox(height: 14),

           _buildSearchBar(),

           const SizedBox(height: 12),

           if (!_dialogOpen &&
               (c.refreshWarning != null ||
                   (c.hasError &&
                       c.products.isNotEmpty))) ...[
            _buildInfoBanner(
             icon: c.refreshWarning != null
                 ? Icons.info_outline_rounded
                 : Icons.error_outline_rounded,
             message: c.refreshWarning ??
                 c.error ??
                 'Unable to load products.',
             color: c.refreshWarning != null
                 ? const Color(0xFFB45309)
                 : colors.error,
             dismissible: true,
            ),

            const SizedBox(height: 10),
           ],


           SizedBox(
            height: 3,
            child: c.isRefreshing
                ? LinearProgressIndicator(
             borderRadius:
             BorderRadius.circular(8),
             color: AppColors.primaryLight,
            )
                : const SizedBox.expand(),
           ),

           const SizedBox(height: 8),

           Expanded(
            child: _buildProductList(products),
           ),
          ],
         );
        },
       ),
      ),
     ),
    ],
   ),
  );
 }

 // ====================================================
 // MODERN GLASS HEADER
 // ====================================================

 Widget _buildHeader() {
  return ClipRRect(
   borderRadius: BorderRadius.circular(28),
   child: BackdropFilter(
    filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
    child: Container(
     padding: const EdgeInsets.symmetric(
      horizontal: 18,
      vertical: 18,
     ),
     decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(28),
      gradient: LinearGradient(
       begin: Alignment.topLeft,
       end: Alignment.bottomRight,
       colors: isDark
           ? [
        const Color(0xFF1C2A24).withValues(alpha: 0.90),
        const Color(0xFF14201B).withValues(alpha: 0.86),
       ]
           : [
        Colors.white.withValues(alpha: 0.78),
        const Color(0xFFF3FBF6).withValues(alpha: 0.70),
       ],
      ),
      border: Border.all(
       color: isDark
           ? Colors.white.withValues(alpha: 0.08)
           : Colors.white.withValues(alpha: 0.55),
       width: 1.2,
      ),
      boxShadow: [
       BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.10),
        blurRadius: 22,
        offset: const Offset(0, 10),
       ),
      ],
     ),
     child: LayoutBuilder(
      builder: (context, constraints) {
       final compact = constraints.maxWidth < 560;

       return Row(
        children: [
         Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
           borderRadius: BorderRadius.circular(20),
           gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
             AppColors.primaryLight,
             AppColors.primary,
             AppColors.primaryDark,
            ],
           ),
           boxShadow: [
            BoxShadow(
             color: AppColors.primary.withValues(alpha: 0.32),
             blurRadius: 18,
             offset: const Offset(0, 8),
            ),
           ],
          ),
          child: const Icon(
           Icons.inventory_2_rounded,
           color: Colors.white,
           size: 30,
          ),
         ),
         const SizedBox(width: 16),
         Expanded(
          child: Column(
           crossAxisAlignment: CrossAxisAlignment.start,
           children: [
            Text(
             'Products',
             maxLines: 1,
             overflow: TextOverflow.ellipsis,
             style: TextStyle(
              color: isDark ? Colors.white : const Color(0xFF18211D),
              fontSize: 20,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.4,
             ),
            ),
            const SizedBox(height: 4),
            Text(
             'Manage your product catalogue',
             maxLines: 1,
             overflow: TextOverflow.ellipsis,
             style: TextStyle(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.72)
                  : const Color(0xFF4C5B53),
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
             ),
            ),
           ],
          ),
         ),
         if (!compact) ...[
          Container(
           padding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 10,
           ),
           decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: isDark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.white.withValues(alpha: 0.48),
            border: Border.all(
             color: isDark
                 ? Colors.white.withValues(alpha: 0.10)
                 : Colors.white.withValues(alpha: 0.55),
            ),
           ),
           child: Column(
            children: [
             Text(
              '${c.count}',
              style: const TextStyle(
               color: AppColors.primary,
               fontSize: 18,
               fontWeight: FontWeight.w900,
              ),
             ),
             Text(
              'Total Items',
              style: TextStyle(
               color: isDark
                   ? Colors.white.withValues(alpha: 0.70)
                   : const Color(0xFF52625A),
               fontSize: 11,
               fontWeight: FontWeight.w700,
              ),
             ),
            ],
           ),
          ),
          const SizedBox(width: 14),
         ],
         DecoratedBox(
          decoration: BoxDecoration(
           borderRadius: BorderRadius.circular(18),
           gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
             AppColors.primaryLight,
             AppColors.primary,
             AppColors.primaryDark,
            ],
           ),
           boxShadow: [
            BoxShadow(
             color: AppColors.primary.withValues(alpha: 0.26),
             blurRadius: 14,
             offset: const Offset(0, 8),
            ),
           ],
          ),
          child: FilledButton.icon(
           onPressed: c.canAddProduct ? () => _edit() : null,
           style: FilledButton.styleFrom(
            backgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            foregroundColor: Colors.white,
            padding: EdgeInsets.symmetric(
             horizontal: compact ? 14 : 20,
             vertical: 18,
            ),
            shape: RoundedRectangleBorder(
             borderRadius: BorderRadius.circular(18),
            ),
           ),
           icon: const Icon(Icons.add_rounded, size: 22),
           label: Text(
            compact ? 'Add' : 'Add Item',
            style: const TextStyle(
             fontWeight: FontWeight.w800,
             fontSize: 14,
            ),
           ),
          ),
         ),
        ],
       );
      },
     ),
    ),
   ),
  );
 }

 Widget _buildCountCard() {
  return Container(
   padding: const EdgeInsets.symmetric(
    horizontal: 18,
    vertical: 8,
   ),
   decoration: BoxDecoration(
    color: colors.primary.withValues(alpha: 0.08),
    borderRadius: BorderRadius.circular(15),
   ),
   child: Column(
    children: [
     Text(
      '${c.count}',
      style: TextStyle(
       color: colors.primary,
       fontSize: 21,
       fontWeight: FontWeight.w900,
      ),
     ),

     Text(
      'Total Items',
      style: TextStyle(
       color: colors.onSurfaceVariant,
       fontSize: 10,
       fontWeight: FontWeight.w600,
      ),
     ),
    ],
   ),
  );
 }

 // ====================================================
 // SEARCH BAR WITH CLEAR ICON
 // ====================================================

 Widget _buildSearchBar() {
  return Row(
   children: [
    Expanded(
     child: ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: BackdropFilter(
       filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
       child: Container(
        decoration: BoxDecoration(
         borderRadius: BorderRadius.circular(22),
         gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [
           const Color(0xFF1A2923).withValues(alpha: 0.82),
           const Color(0xFF12201B).withValues(alpha: 0.78),
          ]
              : [
           Colors.white.withValues(alpha: 0.72),
           const Color(0xFFF4FBF7).withValues(alpha: 0.64),
          ],
         ),
         border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.white.withValues(alpha: 0.56),
         ),
         boxShadow: [
          BoxShadow(
           color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.08),
           blurRadius: 14,
           offset: const Offset(0, 6),
          ),
         ],
        ),
        child: TextField(
         controller: _searchController,
         focusNode: _searchFocus,
         enabled: !c.isSessionLocked,
         onChanged: _onSearchChanged,
         style: TextStyle(
          color: isDark ? Colors.white : const Color(0xFF18211D),
          fontSize: 14,
          fontWeight: FontWeight.w700,
         ),
         decoration: InputDecoration(
          hintText: 'Search by Item No or Name',
          hintStyle: TextStyle(
           color: isDark
               ? Colors.white.withValues(alpha: 0.52)
               : const Color(0xFF617168),
           fontSize: 13.5,
           fontWeight: FontWeight.w500,
          ),
          prefixIcon: const Icon(
           Icons.search_rounded,
           color: AppColors.primary,
           size: 24,
          ),
          suffixIcon: _searchController.text.isNotEmpty
              ? IconButton(
           tooltip: 'Clear search',
           onPressed: c.isSessionLocked
               ? null
               : () => _clearSearch(),
           icon: Icon(
            Icons.cancel_rounded,
            color: isDark
                ? Colors.white.withValues(alpha: 0.65)
                : const Color(0xFF5E6A63),
            size: 20,
           ),
          )
              : null,
          filled: true,
          fillColor: Colors.transparent,
          contentPadding: const EdgeInsets.symmetric(
           horizontal: 16,
           vertical: 18,
          ),
          border: OutlineInputBorder(
           borderRadius: BorderRadius.circular(22),
           borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
           borderRadius: BorderRadius.circular(22),
           borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
           borderRadius: BorderRadius.circular(22),
           borderSide: const BorderSide(
            color: AppColors.primary,
            width: 1.3,
           ),
          ),
         ),
        ),
       ),
      ),
     ),
    ),
    const SizedBox(width: 12),
    ClipRRect(
     borderRadius: BorderRadius.circular(20),
     child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
      child: Container(
       width: 68,
       height: 68,
       decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
         begin: Alignment.topLeft,
         end: Alignment.bottomRight,
         colors: isDark
             ? [
          const Color(0xFF1A2923).withValues(alpha: 0.82),
          const Color(0xFF12201B).withValues(alpha: 0.78),
         ]
             : [
          Colors.white.withValues(alpha: 0.72),
          const Color(0xFFF4FBF7).withValues(alpha: 0.64),
         ],
        ),
        border: Border.all(
         color: isDark
             ? Colors.white.withValues(alpha: 0.08)
             : Colors.white.withValues(alpha: 0.56),
        ),
        boxShadow: [
         BoxShadow(
          color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.08),
          blurRadius: 14,
          offset: const Offset(0, 6),
         ),
        ],
       ),
       child: IconButton(
        tooltip: c.isOffline
            ? 'Refresh requires Online Mode'
            : 'Refresh product list',
        onPressed: c.canRefreshProducts ? _refreshProducts : null,
        icon: c.isRefreshing
            ? const SizedBox(
         width: 22,
         height: 22,
         child: CircularProgressIndicator(
          strokeWidth: 2.5,
          color: AppColors.primary,
         ),
        )
            : const Icon(
         Icons.refresh_rounded,
         color: AppColors.primary,
         size: 28,
        ),
       ),
      ),
     ),
    ),
   ],
  );
 }

 // ====================================================
 // INFORMATION BANNER
 // ====================================================

 Widget _buildInfoBanner({
  required IconData icon,
  required String message,
  required Color color,
  bool dismissible = false,
 }) {
  return Container(
   width: double.infinity,
   padding: const EdgeInsets.all(12),
   decoration: BoxDecoration(
    color: colors.surface.withValues(alpha: 0.96),
    borderRadius: BorderRadius.circular(14),
    border: Border.all(
     color: color.withValues(alpha: 0.4),
    ),
   ),
   child: Row(
    children: [
     Icon(
      icon,
      color: color,
      size: 21,
     ),

     const SizedBox(width: 10),

     Expanded(
      child: Text(
       message,
       style: TextStyle(
        color: colors.onSurface,
        fontSize: 12,
        fontWeight: FontWeight.w600,
       ),
      ),
     ),

     if (dismissible)
      IconButton(
       tooltip: 'Dismiss',
       onPressed: c.clearError,
       icon: Icon(
        Icons.close_rounded,
        color: color,
        size: 18,
       ),
      ),
    ],
   ),
  );
 }



 // ====================================================
 // RESPONSIVE PRODUCT GRID
 // ====================================================

 Widget _buildProductList(
     List<POSProduct> products,
     ) {
  if (c.isSessionLocked) {
   return _buildEmptyState(
    icon: Icons.lock_outline_rounded,
    title: 'Session Unavailable',
    message:
    'Location session is temporarily unavailable.',
   );
  }

  if ((c.isLoading || c.isRefreshing) &&
      c.products.isEmpty) {
   return Center(
    child: CircularProgressIndicator(
     color: AppColors.primaryLight,
    ),
   );
  }

  if (c.products.isEmpty) {
   return _buildEmptyState(
    icon: c.isOffline
        ? Icons.cloud_off_rounded
        : Icons.inventory_2_outlined,
    title: 'No Products Available',
    message: c.emptyMessage,
    action: c.isOnline
        ? FilledButton.icon(
     onPressed: c.canRefreshProducts
         ? _refreshProducts
         : null,
     icon: const Icon(Icons.refresh_rounded),
     label: const Text('Refresh Products'),
    )
        : null,
   );
  }

  if (products.isEmpty) {
   return _buildEmptyState(
    icon: Icons.search_off_rounded,
    title: 'No Matching Products',
    message:
    'Try another item number or product name.',
    action: OutlinedButton.icon(
     onPressed: () => _clearSearch(),
     icon: const Icon(Icons.close_rounded),
     label: const Text('Clear Search'),
    ),
   );
  }

  return LayoutBuilder(
   builder: (context, constraints) {
    final width = constraints.maxWidth;

    // Desktop: 3 cards in one row.
    // Medium window: 2 cards.
    // Small window: 1 card.

    final columns = width >= 850
        ? 3
        : width >= 520
        ? 2
        : 1;

    final textScaler = MediaQuery.textScalerOf(context);
    final textScale = textScaler.scale(1.0);

// Calculate available width for each product card.
    final cardWidth =
        (width - 13 - ((columns - 1) * 14)) / columns;

    final nameWidth =
    (cardWidth - 36).clamp(1.0, double.infinity).toDouble();

// Calculate the height required to display full item names.
    double maxNameHeight = 0;

    for (final product in products) {
     final painter = TextPainter(
      text: TextSpan(
       text: product.name,
       style: DefaultTextStyle.of(context).style.merge(
        const TextStyle(
         fontSize: 16,
         fontWeight: FontWeight.w800,
         height: 1.25,
        ),
       ),
      ),
      textDirection: Directionality.of(context),
      textScaler: textScaler,
     )..layout(maxWidth: nameWidth);

     if (painter.height > maxNameHeight) {
      maxNameHeight = painter.height;
     }

     painter.dispose();
    }

    final cardHeight = (
        164.0 +
            maxNameHeight +
            (textScale > 1 ? (textScale - 1) * 90 : 0)
    ).clamp(130.0, double.infinity).toDouble();

    return Container(
     decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(24),
      color: Colors.transparent,
     ),
     child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Scrollbar(
       controller: _scrollController,
       thumbVisibility: true,
       trackVisibility: true,
       interactive: true,
       thickness: 7,
       radius: const Radius.circular(10),
       child: GridView.builder(
        controller: _scrollController,
        primary: false,
        physics: const ClampingScrollPhysics(),
        padding: const EdgeInsets.only(
         right: 13,
         bottom: 16,
         top: 4,
        ),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
         crossAxisCount: columns,
         crossAxisSpacing: 14,
         mainAxisSpacing: 14,
         mainAxisExtent: cardHeight,
        ),
        itemCount: products.length,
        itemBuilder: (context, index) {
         final product = products[index];
         return _ProductCard(
          key: ValueKey(product.id),
          product: product,
          isOnline: c.isOnline,
          onEdit: c.canEditProduct && product.isSynced
              ? () => _edit(product)
              : null,
         );
        },
       ),
      ),
     ),
    );
   },
  );
 }

 // ====================================================
 // EMPTY STATE
 // ====================================================

 Widget _buildEmptyState({
  required IconData icon,
  required String title,
  required String message,
  Widget? action,
 }) {
  return Center(
   child: SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: ConstrainedBox(
     constraints: const BoxConstraints(
      maxWidth: 450,
     ),
     child: Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
       color: colors.surface.withValues(alpha: 0.94),
       borderRadius: BorderRadius.circular(25),
       border: Border.all(
        color: colors.outlineVariant,
       ),
      ),
      child: Column(
       mainAxisSize: MainAxisSize.min,
       children: [
        Container(
         width: 78,
         height: 78,
         decoration: BoxDecoration(
          color: colors.primary.withValues(
           alpha: 0.10,
          ),
          borderRadius: BorderRadius.circular(25),
         ),
         child: Icon(
          icon,
          color: colors.primary,
          size: 38,
         ),
        ),

        const SizedBox(height: 20),

        Text(
         title,
         textAlign: TextAlign.center,
         style: TextStyle(
          color: colors.onSurface,
          fontSize: 21,
          fontWeight: FontWeight.w900,
         ),
        ),

        const SizedBox(height: 10),

        Text(
         message,
         textAlign: TextAlign.center,
         style: TextStyle(
          color: colors.onSurfaceVariant,
          fontSize: 13,
          height: 1.6,
         ),
        ),

        if (action != null) ...[
         const SizedBox(height: 20),
         action,
        ],
       ],
      ),
     ),
    ),
   ),
  );
 }
}

// ======================================================
// MODERN PRODUCT GRID CARD
// ======================================================


class _ProductCard extends StatefulWidget {
 const _ProductCard({
  super.key,
  required this.product,
  required this.isOnline,
  required this.onEdit,
 });

 final POSProduct product;
 final bool isOnline;
 final VoidCallback? onEdit;

 @override
 State<_ProductCard> createState() =>
     _ProductCardState();
}

class _ProductCardState extends State<_ProductCard> {
 bool _hovered = false;

 @override
 Widget build(BuildContext context) {
  final product = widget.product;
  final theme = Theme.of(context);

  final dark =
      theme.brightness == Brightness.dark;

  final accent = dark
      ? const Color(0xFF6EE7A0)
      : AppColors.primary;

  final titleColor = dark
      ? const Color(0xFFF4FFF8)
      : const Color(0xFF14291C);

  final mutedColor = dark
      ? const Color(0xFFBACCC0)
      : const Color(0xFF52655A);

  final borderRadius = BorderRadius.circular(22);

  return MouseRegion(
   onEnter: (_) {
    setState(() => _hovered = true);
   },
   onExit: (_) {
    setState(() => _hovered = false);
   },
   child: AnimatedContainer(
    duration: const Duration(milliseconds: 160),

    decoration: BoxDecoration(
     borderRadius: borderRadius,

     boxShadow: [
      BoxShadow(
       color: _hovered
           ? accent.withValues(alpha: 0.18)
           : Colors.black.withValues(
        alpha: dark ? 0.22 : 0.08,
       ),
       blurRadius: _hovered ? 18 : 12,
       offset: const Offset(0, 5),
      ),
     ],
    ),

    child: ClipRRect(
     borderRadius: borderRadius,

     child: BackdropFilter(
      filter: ImageFilter.blur(
       sigmaX: 18,
       sigmaY: 18,
      ),

      child: Container(
       padding: const EdgeInsets.all(14),

       decoration: BoxDecoration(
        borderRadius: borderRadius,

        gradient: LinearGradient(
         begin: Alignment.topLeft,
         end: Alignment.bottomRight,

         colors: dark
             ? [
          const Color(0xFF203329)
              .withValues(alpha: 0.94),
          const Color(0xFF14251C)
              .withValues(alpha: 0.86),
         ]
             : [
          Colors.white.withValues(
           alpha: 0.90,
          ),
          const Color(0xFFE8F5EB)
              .withValues(alpha: 0.82),
         ],
        ),

        border: Border.all(
         color: _hovered
             ? accent.withValues(alpha: 0.85)
             : Colors.white.withValues(
          alpha: dark ? 0.14 : 0.72,
         ),
         width: 1.3,
        ),
       ),

       child: Column(
        crossAxisAlignment:
        CrossAxisAlignment.start,

        children: [
         // ====================================
         // ITEM CODE AND PRODUCT ICON
         // ====================================

         Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
           // ITEM NO
           Tooltip(
            message: 'Item No: ${product.displayItemNo}',
            child: Container(
             constraints: const BoxConstraints(
              minWidth: 40,
              maxWidth: 90,
             ),
             height: 38,
             padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 6,
             ),
             alignment: Alignment.center,
             decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
               color: accent.withValues(alpha: 0.18),
              ),
             ),
             child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
               product.displayItemNo,
               style: TextStyle(
                color: accent,
                fontSize: 14,
                fontWeight: FontWeight.w800,
               ),
              ),
             ),
            ),
           ),

           const SizedBox(width: 12),

           // PRODUCT NAME
           Expanded(
            child: Tooltip(
             message: product.name,
             child: Text(
              product.name,
              softWrap: true,
              textAlign: TextAlign.start,
              style: TextStyle(
               color: titleColor,
               fontSize: 16,
               height: 1.25,
               fontWeight: FontWeight.w800,
              ),
             ),
            ),
           ),
          ],
         ),

         const SizedBox(height: 15),

         Container(
          height: 1,
          width: double.infinity,

          color: accent.withValues(
           alpha: 0.16,
          ),
         ),

         const SizedBox(height: 10),

         // ====================================
         // MRP AND EDIT BUTTON
         // ====================================

         Row(
          crossAxisAlignment:
          CrossAxisAlignment.center,

          children: [
           Expanded(
            child: Column(
             mainAxisSize: MainAxisSize.min,

             crossAxisAlignment:
             CrossAxisAlignment.start,

             children: [
              Text(
               'MRP',

               style: TextStyle(
                color: mutedColor,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
               ),
              ),

              const SizedBox(height: 3),

              FittedBox(
               fit: BoxFit.scaleDown,
               alignment: Alignment.centerLeft,

               child: Text(
                '₹${product.formattedPrice}',

                style: TextStyle(
                 color: accent,
                 fontSize: 24,
                 fontWeight: FontWeight.w900,
                 letterSpacing: -0.5,
                ),
               ),
              ),
             ],
            ),
           ),

           const SizedBox(width: 8),

           Tooltip(
            message: !widget.isOnline
                ? 'Editing requires Online Mode'
                : !product.isSynced
                ? 'Refresh product list first'
                : 'Edit Product',

            child: FilledButton.icon(
             onPressed: widget.onEdit,

             icon: const Icon(
              Icons.edit_outlined,
              size: 16,
             ),

             label: const Text(
              'Edit',

              style: TextStyle(
               fontSize: 13,
               fontWeight: FontWeight.w700,
              ),
             ),

             style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,

              foregroundColor: Colors.white,

              disabledBackgroundColor:
              accent.withValues(alpha: 0.08),

              disabledForegroundColor:
              mutedColor.withValues(alpha: 0.65),

              padding:
              const EdgeInsets.symmetric(
               horizontal: 14,
               vertical: 11,
              ),

              elevation: 0,

              shape: RoundedRectangleBorder(
               borderRadius:
               BorderRadius.circular(12),
              ),
             ),
            ),
           ),
          ],
         ),
        ],
       ),
      ),
     ),
    ),
   ),
  );
 }
}


// ======================================================
// ADD / EDIT PRODUCT DIALOG
// ======================================================

class _ProductEditDialog extends StatefulWidget {
 const _ProductEditDialog({
  required this.controller,
  this.product,
 });

 final ProductController controller;

 final POSProduct? product;

 @override
 State<_ProductEditDialog> createState() =>
     _ProductEditDialogState();
}

class _ProductEditDialogState
    extends State<_ProductEditDialog> {
 final _formKey = GlobalKey<FormState>();

 late final TextEditingController _itemNo;

 late final TextEditingController _name;

 late final TextEditingController _price;

 bool _saving = false;

 bool _refreshRequired = false;

 String? _error;

 ProductController get c => widget.controller;

 POSProduct? get p => widget.product;

 bool get isEditing => p != null;

 @override
 void initState() {
  super.initState();

  _itemNo = TextEditingController(
   text: p?.itemNo ?? '',
  );

  _name = TextEditingController(
   text: p?.name ?? '',
  );

  _price = TextEditingController(
   text: p?.price.toString() ?? '',
  );
 }

 @override
 void dispose() {
  _itemNo.dispose();
  _name.dispose();
  _price.dispose();

  super.dispose();
 }

 // ====================================================
 // SAVE AND AUTOMATIC REFRESH
 // ====================================================

 Future<void> _save() async {
  if (_saving ||
      _refreshRequired ||
      !c.canManageProducts) {
   return;
  }

  if (_formKey.currentState?.validate() != true) {
   return;
  }

  final itemNo = _itemNo.text.trim();

  final name = _name.text.trim();

  final price = double.tryParse(
   _price.text.trim(),
  );

  if (price == null ||
      !price.isFinite ||
      price <= 0) {
   return;
  }

  FocusScope.of(context).unfocus();

  setState(() {
   _saving = true;
   _error = null;
  });

  final POSProduct? saved;

  if (isEditing) {
   saved = await c.updateProduct(
    p!.copyWith(
     itemNo: itemNo,
     name: name,
     price: price,
    ),
   );
  } else {
   saved = await c.addProduct(
    itemNo: itemNo,
    name: name,
    price: price,
   );
  }

  if (!mounted) return;

  if (saved != null) {
   setState(() {
    _saving = false;
   });

   Navigator.of(context).pop(true);

   return;
  }

  final message =
      c.error ?? 'Unable to save product.';

  setState(() {
   _saving = false;
   _error = message;

   // Prevent duplicate submission after server success
   // when local download or local update failed.

   _refreshRequired = message
       .toLowerCase()
       .contains('successfully on server');
  });
 }

 // ====================================================
 // DIALOG UI
 // ====================================================

 @override
 Widget build(BuildContext context) {
  final colors = Theme.of(context).colorScheme;

  return PopScope(
   canPop: !_saving,
   child: Dialog(
    backgroundColor: colors.surface,
    elevation: 18,
    insetPadding: const EdgeInsets.all(20),
    shape: RoundedRectangleBorder(
     borderRadius: BorderRadius.circular(25),
    ),
    child: ConstrainedBox(
     constraints: const BoxConstraints(
      maxWidth: 480,
     ),
     child: ListenableBuilder(
      listenable: c,
      builder: (context, _) {
       final enabled =
           !_saving &&
               !_refreshRequired &&
               c.canManageProducts;

       return SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: Form(
         key: _formKey,
         child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment:
          CrossAxisAlignment.start,
          children: [
           _buildHeader(colors),

           const SizedBox(height: 22),

           Text(
            'PRODUCT INFORMATION',
            style: TextStyle(
             color: colors.primary,
             fontSize: 11,
             fontWeight: FontWeight.w900,
             letterSpacing: 1.2,
            ),
           ),

           const SizedBox(height: 15),

           _buildField(
            controller: _itemNo,
            label: 'Item No',
            hint: 'Enter item code',
            icon: Icons.tag_rounded,
            enabled: enabled,
            autofocus: !isEditing,
            validator: (value) {
             if (value == null ||
                 value.trim().isEmpty) {
              return 'Item No is required';
             }

             return null;
            },
           ),

           const SizedBox(height: 14),

           _buildField(
            controller: _name,
            label: 'Item Name',
            hint: 'Enter product name',
            icon: Icons.inventory_2_outlined,
            enabled: enabled,
            validator: (value) {
             if (value == null ||
                 value.trim().isEmpty) {
              return 'Item name is required';
             }

             return null;
            },
           ),

           const SizedBox(height: 14),

           _buildField(
            controller: _price,
            label: 'MRP',
            hint: 'Enter product price',
            icon: Icons.currency_rupee_rounded,
            enabled: enabled,
            keyboardType:
            const TextInputType.numberWithOptions(
             decimal: true,
            ),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
             if (enabled) _save();
            },
            validator: (value) {
             final price = double.tryParse(
              value?.trim() ?? '',
             );

             if (price == null ||
                 !price.isFinite ||
                 price <= 0) {
              return 'Enter a valid MRP greater than 0';
             }

             return null;
            },
           ),

           if (!c.isOnline ||
               c.isSessionLocked) ...[
            const SizedBox(height: 14),

            _buildNotice(
             c.isSessionLocked
                 ? 'Session is temporarily unavailable.'
                 : 'Switch to Online Mode to save items.',
             warning: true,
            ),
           ],

           if (_error != null) ...[
            const SizedBox(height: 14),

            _buildNotice(_error!),
           ],

           if (_refreshRequired) ...[
            const SizedBox(height: 10),

            _buildNotice(
             'Close this dialog and refresh the '
                 'product list before trying again.',
             warning: true,
            ),
           ],

           if (_saving) ...[
            const SizedBox(height: 18),

            LinearProgressIndicator(
             borderRadius:
             BorderRadius.circular(6),
            ),

            const SizedBox(height: 8),

            Text(
             c.isRefreshing
                 ? 'Downloading latest product list...'
                 : 'Saving product on server...',
             style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 12,
             ),
            ),
           ],

           const SizedBox(height: 22),

           Row(
            children: [
             Expanded(
              child: OutlinedButton(
               onPressed: _saving
                   ? null
                   : () =>
                   Navigator.of(context)
                       .pop(false),
               style: OutlinedButton.styleFrom(
                padding:
                const EdgeInsets.symmetric(
                 vertical: 15,
                ),
                shape: RoundedRectangleBorder(
                 borderRadius:
                 BorderRadius.circular(13),
                ),
               ),
               child: Text(
                _refreshRequired
                    ? 'Close'
                    : 'Cancel',
               ),
              ),
             ),

             const SizedBox(width: 12),

             Expanded(
              child: FilledButton.icon(
               onPressed:
               enabled ? _save : null,
               style: FilledButton.styleFrom(
                backgroundColor:
                AppColors.primary,
                foregroundColor: Colors.white,
                padding:
                const EdgeInsets.symmetric(
                 vertical: 15,
                ),
                shape: RoundedRectangleBorder(
                 borderRadius:
                 BorderRadius.circular(13),
                ),
               ),
               icon: _saving
                   ? const SizedBox(
                width: 17,
                height: 17,
                child:
                CircularProgressIndicator(
                 strokeWidth: 2,
                ),
               )
                   : const Icon(
                Icons.check_rounded,
                size: 19,
               ),
               label: Text(
                _saving
                    ? c.isRefreshing
                    ? 'Refreshing...'
                    : 'Saving...'
                    : isEditing
                    ? 'Update Item'
                    : 'Save Item',
               ),
              ),
             ),
            ],
           ),
          ],
         ),
        ),
       );
      },
     ),
    ),
   ),
  );
 }

 // ====================================================
 // DIALOG HEADER
 // ====================================================

 Widget _buildHeader(ColorScheme colors) {
  return Container(
   padding: const EdgeInsets.all(15),
   decoration: BoxDecoration(
    borderRadius: BorderRadius.circular(19),
    gradient: const LinearGradient(
     begin: Alignment.topLeft,
     end: Alignment.bottomRight,
     colors: [
      AppColors.primaryLight,
      AppColors.primary,
      AppColors.primaryDark,
     ],
    ),
   ),
   child: Row(
    children: [
     Container(
      width: 43,
      height: 43,
      decoration: BoxDecoration(
       color: Colors.white.withValues(alpha: 0.18),
       borderRadius: BorderRadius.circular(13),
      ),
      child: Icon(
       isEditing
           ? Icons.edit_rounded
           : Icons.add_box_rounded,
       color: Colors.white,
       size: 24,
      ),
     ),

     const SizedBox(width: 12),

     Expanded(
      child: Column(
       crossAxisAlignment:
       CrossAxisAlignment.start,
       children: [
        Text(
         isEditing ? 'Edit Product' : 'Add Product',
         style: const TextStyle(
          color: Colors.white,
          fontSize: 19,
          fontWeight: FontWeight.w900,
         ),
        ),

        const SizedBox(height: 4),

        const Text(
         'Save and refresh product details online',
         style: TextStyle(
          color: Colors.white70,
          fontSize: 11,
         ),
        ),
       ],
      ),
     ),

     IconButton(
      tooltip: 'Close',
      onPressed: _saving
          ? null
          : () => Navigator.of(context).pop(false),
      icon: const Icon(
       Icons.close_rounded,
       color: Colors.white,
      ),
     ),
    ],
   ),
  );
 }

 // ====================================================
 // PRODUCT FORM FIELD
 // ====================================================

 Widget _buildField({
  required TextEditingController controller,
  required String label,
  required String hint,
  required IconData icon,
  required bool enabled,
  bool autofocus = false,
  TextInputType? keyboardType,
  TextInputAction textInputAction =
      TextInputAction.next,
  String? Function(String?)? validator,
  ValueChanged<String>? onSubmitted,
 }) {
  final colors = Theme.of(context).colorScheme;

  return TextFormField(
   controller: controller,
   enabled: enabled,
   autofocus: autofocus,
   keyboardType: keyboardType,
   textInputAction: textInputAction,
   validator: validator,
   onFieldSubmitted: onSubmitted,
   style: TextStyle(
    color: colors.onSurface,
    fontSize: 14,
    fontWeight: FontWeight.w600,
   ),
   decoration: InputDecoration(
    labelText: label,
    hintText: hint,
    prefixIcon: Icon(
     icon,
     size: 21,
     color: colors.primary,
    ),
    filled: true,
    fillColor: colors.surfaceContainerHighest
        .withValues(alpha: 0.35),
    contentPadding: const EdgeInsets.symmetric(
     horizontal: 16,
     vertical: 17,
    ),
    border: OutlineInputBorder(
     borderRadius: BorderRadius.circular(14),
    ),
    enabledBorder: OutlineInputBorder(
     borderRadius: BorderRadius.circular(14),
     borderSide: BorderSide(
      color: colors.outlineVariant,
     ),
    ),
    focusedBorder: OutlineInputBorder(
     borderRadius: BorderRadius.circular(14),
     borderSide: BorderSide(
      color: colors.primary,
      width: 1.7,
     ),
    ),
    errorBorder: OutlineInputBorder(
     borderRadius: BorderRadius.circular(14),
     borderSide: BorderSide(
      color: colors.error,
     ),
    ),
   ),
  );
 }

 // ====================================================
 // ERROR AND WARNING
 // ====================================================

 Widget _buildNotice(
     String message, {
      bool warning = false,
     }) {
  final colors = Theme.of(context).colorScheme;

  final color = warning
      ? const Color(0xFFB45309)
      : colors.error;

  return Container(
   width: double.infinity,
   padding: const EdgeInsets.all(12),
   decoration: BoxDecoration(
    color: color.withValues(alpha: 0.08),
    borderRadius: BorderRadius.circular(12),
    border: Border.all(
     color: color.withValues(alpha: 0.35),
    ),
   ),
   child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
     Icon(
      warning
          ? Icons.info_outline_rounded
          : Icons.error_outline_rounded,
      color: color,
      size: 18,
     ),

     const SizedBox(width: 8),

     Expanded(
      child: Text(
       message,
       style: TextStyle(
        color: colors.onSurface,
        fontWeight: FontWeight.w600,
        fontSize: 12,
       ),
      ),
     ),
    ],
   ),
  );
 }
}
