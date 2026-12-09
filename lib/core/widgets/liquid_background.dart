import 'package:flutter/material.dart';

class LiquidBackground extends StatelessWidget {
 const LiquidBackground({super.key});

 @override
 Widget build(BuildContext context) {
  return Positioned.fill(
   child: Image.asset(
    'assets/images/bgii.png',
    fit: BoxFit.cover,
   ),
  );
 }
}