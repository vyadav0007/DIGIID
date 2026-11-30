import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:digiid/constants/theme.dart';
import 'package:digiid/models/vault_models.dart';
import 'package:digiid/services/api_service.dart';
import 'package:digiid/widgets/common_widgets.dart';

class CardManagementScreen extends StatefulWidget {
  const CardManagementScreen({super.key});

  @override
  State<CardManagementScreen> createState() => _CardManagementScreenState();
}

class _CardManagementScreenState extends State<CardManagementScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  List<RfidCardModel> _cards = [];
  final TextEditingController _uidController = TextEditingController();
  final TextEditingController _labelController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadCards();
  }

  @override
  void dispose() {
    _uidController.dispose();
    _labelController.dispose();
    super.dispose();
  }

  Future<void> _loadCards() async {
    setState(() => _isLoading = true);
    try {
      final list = await _api.getCards();
      if (!mounted) return;
      setState(() {
        _cards = list;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to load cards: $e')));
    }
  }

  Future<void> _linkCardModal() async {
    _uidController.clear();
    _labelController.clear();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, _) {
          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28.0)),
            ),
            padding: EdgeInsets.only(
              left: 24.w,
              right: 24.w,
              top: 24.h,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 24.h,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Register Physical RFID Card',
                      style: GoogleFonts.roboto(
                        fontSize: 18.sp,
                        fontWeight: FontWeight.w700,
                        color: DigiColors.primaryDark,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                SizedBox(height: 8.h),
                Text(
                  'The UID is a lookup value only; your authenticated DIGIID session controls access.',
                  style: GoogleFonts.roboto(
                    fontSize: 12.sp,
                    color: DigiColors.textSubtle,
                  ),
                ),
                SizedBox(height: 20.h),

                Text(
                  'New cards remain pending until you scan the same physical card with the paired ESP32 reader in the DIGIID scanner, then activate it.',
                  style: GoogleFonts.roboto(
                    fontSize: 12.sp,
                    color: DigiColors.textSubtle,
                  ),
                ),
                SizedBox(height: 16.h),

                DigiInputWidget(
                  controller: _uidController,
                  hintText: '63:24:CB:F5',
                  labelText: 'RFID UID (4, 7, OR 10 BYTES)',
                  prefixIcon: Icons.qr_code,
                ),
                SizedBox(height: 12.h),
                DigiInputWidget(
                  controller: _labelController,
                  hintText: 'Primary card',
                  labelText: 'CARD LABEL',
                  prefixIcon: Icons.label_outline,
                ),
                SizedBox(height: 24.h),

                DigiPrimaryButton(
                  text: 'Confirm & Link Card',
                  onPressed: () async {
                    Navigator.pop(ctx);
                    setState(() => _isLoading = true);
                    try {
                      await _api.registerCard(
                        uid: _uidController.text,
                        label: _labelController.text,
                      );
                      await _loadCards();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Card registered as pending. Scan it with the paired ESP32 reader to verify it.',
                            ),
                          ),
                        );
                      }
                    } catch (e) {
                      setState(() => _isLoading = false);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Failed to link card: $e')),
                        );
                      }
                    }
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _unlinkCard(String cardId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke Card?'),
        content: const Text(
          'This disables the physical card. Its revoked record is retained so it cannot be silently re-linked.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Revoke',
              style: TextStyle(color: DigiColors.danger),
            ),
          ),
        ],
      ),
    );
    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        await _api.unlinkCard(cardId);
        await _loadCards();
      } catch (_) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeCards = _cards
        .where((card) => card.status == 'ACTIVE')
        .toList();
    final activeCard = activeCards.isEmpty ? null : activeCards.first;
    return Scaffold(
      backgroundColor: DigiColors.primaryDark,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new,
            color: Colors.white,
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Physical Card Management',
          style: GoogleFonts.roboto(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 18.sp,
          ),
        ),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: DigiColors.accentCyan),
            )
          : Padding(
              padding: EdgeInsets.symmetric(horizontal: 24.w, vertical: 12.h),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Physical Card Visual Preview
                  Container(
                    width: double.infinity,
                    height: 180.h,
                    padding: EdgeInsets.all(20.w),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF2C3E50), Color(0xFF1A252F)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(22.r),
                      border: Border.all(color: Colors.white.withOpacity(0.15)),
                      boxShadow: const [DigiColors.softShadow],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.contactless,
                                  color: DigiColors.accentCyan,
                                  size: 24,
                                ),
                                SizedBox(width: 8.w),
                                Text(
                                  'DIGIID RFID PASS',
                                  style: GoogleFonts.roboto(
                                    color: Colors.white,
                                    letterSpacing: 2.0,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.sp,
                                  ),
                                ),
                              ],
                            ),
                            Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: 10.w,
                                vertical: 3.h,
                              ),
                              decoration: BoxDecoration(
                                color: activeCard != null
                                    ? DigiColors.success.withOpacity(0.2)
                                    : DigiColors.warning.withOpacity(0.2),
                                borderRadius: BorderRadius.circular(10.r),
                              ),
                              child: Text(
                                activeCard != null
                                    ? 'ACTIVE'
                                    : 'NO ACTIVE CARD',
                                style: GoogleFonts.roboto(
                                  color: activeCard != null
                                      ? DigiColors.success
                                      : DigiColors.warning,
                                  fontSize: 10.sp,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          activeCard?.cardUid ??
                              activeCard?.cardReference ??
                              'No active card',
                          style: GoogleFonts.robotoMono(
                            color: Colors.white,
                            fontSize: 18.sp,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 3.0,
                          ),
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              activeCard?.label ?? 'No active card registered',
                              style: GoogleFonts.roboto(
                                color: Colors.white70,
                                fontSize: 12.sp,
                              ),
                            ),
                            const Icon(
                              Icons.fingerprint,
                              color: Colors.white38,
                              size: 28,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: 24.h),

                  // Actions & Cards List
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Registered Cards',
                        style: GoogleFonts.roboto(
                          color: Colors.white,
                          fontSize: 16.sp,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _linkCardModal,
                        icon: const Icon(
                          Icons.add,
                          color: DigiColors.accentCyan,
                          size: 18,
                        ),
                        label: Text(
                          'Pair New Card',
                          style: GoogleFonts.roboto(
                            color: DigiColors.accentCyan,
                            fontWeight: FontWeight.w600,
                            fontSize: 13.sp,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 8.h),

                  Expanded(
                    child: _cards.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.credit_card_off_outlined,
                                  color: Colors.white38,
                                  size: 48,
                                ),
                                SizedBox(height: 12.h),
                                Text(
                                  'No Physical Cards Paired',
                                  style: GoogleFonts.roboto(
                                    color: Colors.white70,
                                    fontSize: 15.sp,
                                  ),
                                ),
                                SizedBox(height: 6.h),
                                Text(
                                  'Scan a card with the configured local ESP32 reader before registration.',
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.roboto(
                                    color: Colors.white38,
                                    fontSize: 12.sp,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: _cards.length,
                            separatorBuilder: (_, __) => SizedBox(height: 12.h),
                            itemBuilder: (context, idx) {
                              final card = _cards[idx];
                              return Container(
                                padding: EdgeInsets.all(16.w),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(18.r),
                                  boxShadow: const [DigiColors.softShadow],
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: EdgeInsets.all(10.w),
                                      decoration: BoxDecoration(
                                        color: DigiColors.accentCyan
                                            .withOpacity(0.12),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.nfc,
                                        color: DigiColors.primaryDark,
                                      ),
                                    ),
                                    SizedBox(width: 14.w),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            card.label ?? 'Unnamed card',
                                            style: GoogleFonts.roboto(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 14.sp,
                                              color: DigiColors.primaryDark,
                                            ),
                                          ),
                                          SizedBox(height: 2.h),
                                          Text(
                                            'UID: ${card.cardUid ?? card.cardReference}',
                                            style: GoogleFonts.robotoMono(
                                              fontSize: 12.sp,
                                              color: DigiColors.textSubtle,
                                            ),
                                          ),
                                          SizedBox(height: 2.h),
                                          Text(
                                            'Registered: ${card.registeredAt ?? card.linkedAt} • Physical: ${card.physicalVerificationStatus}',
                                            style: GoogleFonts.roboto(
                                              fontSize: 10.sp,
                                              color: DigiColors.textSubtle,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          card.status,
                                          style: GoogleFonts.roboto(
                                            fontSize: 10.sp,
                                            fontWeight: FontWeight.w700,
                                            color: card.status == 'ACTIVE'
                                                ? DigiColors.success
                                                : DigiColors.warning,
                                          ),
                                        ),
                                        if (card.status == 'VERIFIED')
                                          TextButton(
                                            onPressed: () async {
                                              final messenger =
                                                  ScaffoldMessenger.of(context);
                                              try {
                                                await _api.activateCard(
                                                  card.cardId,
                                                );
                                                await _loadCards();
                                              } catch (e) {
                                                if (!mounted) return;
                                                messenger.showSnackBar(
                                                  SnackBar(
                                                    content: Text(
                                                      'Failed to activate card: $e',
                                                    ),
                                                  ),
                                                );
                                              }
                                            },
                                            child: const Text('Activate'),
                                          ),
                                        IconButton(
                                          tooltip: 'Revoke card',
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            color: DigiColors.danger,
                                          ),
                                          onPressed: card.status == 'REVOKED'
                                              ? null
                                              : () => _unlinkCard(card.cardId),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
    );
  }
}
