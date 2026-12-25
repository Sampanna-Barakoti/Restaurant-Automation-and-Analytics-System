import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../shared/models/load_status.dart';
import '../../../shared/widgets/state_views.dart';
import '../../offers/bloc/offers_cubit.dart';
import '../../offers/view/offer_card.dart';

/// Everything on offer right now.
class CustomerOffersPage extends StatelessWidget {
  const CustomerOffersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<OffersCubit>().state;
    return RefreshIndicator(
      onRefresh: context.read<OffersCubit>().load,
      child: state.status == LoadStatus.loading
          ? const LoadingView()
          : state.offers.isEmpty
              ? ListView(children: const [
                  SizedBox(height: 120),
                  EmptyView(icon: Icons.local_offer_outlined, message: 'No offers right now. Check back soon'),
                ])
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: state.offers.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 16),
                  itemBuilder: (_, i) => OfferCard(offer: state.offers[i], height: 200, showDetails: true),
                ),
    );
  }
}
