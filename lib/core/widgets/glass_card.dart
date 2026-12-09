import 'dart:ui';
import 'package:flutter/material.dart';
class GlassCard extends StatelessWidget {
 const GlassCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.radius = 24});
 final Widget child; final EdgeInsets padding; final double radius;
 @override Widget build(BuildContext context) { final dark=Theme.of(context).brightness==Brightness.dark; return ClipRRect(borderRadius: BorderRadius.circular(radius), child: BackdropFilter(filter: ImageFilter.blur(sigmaX:22,sigmaY:22), child: Container(padding:padding, decoration:BoxDecoration(color: dark?const Color(0xFF161C2D).withValues(alpha:.72):Colors.white.withValues(alpha:.66), borderRadius:BorderRadius.circular(radius), border:Border.all(color:dark?Colors.white.withValues(alpha:.09):Colors.white.withValues(alpha:.85)), boxShadow:[BoxShadow(color:Colors.black.withValues(alpha:dark ? .16 : .045),blurRadius:25,offset:const Offset(0,10))]), child:child))); }
}
