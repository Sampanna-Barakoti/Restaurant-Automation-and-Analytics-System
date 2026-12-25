import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../shared/models/load_status.dart';
import '../data/offers_api.dart';

class OffersState extends Equatable {
  const OffersState({this.status = LoadStatus.loading, this.offers = const []});
  final LoadStatus status;
  final List<Offer> offers;

  @override
  List<Object?> get props => [status, offers];
}

/// Offers are a nicety: if they cannot load the customer simply sees none, and ordering is unaffected.
class OffersCubit extends Cubit<OffersState> {
  OffersCubit(this._api) : super(const OffersState());
  final OffersApi _api;

  Future<void> load() async {
    try {
      emit(OffersState(status: LoadStatus.ready, offers: await _api.current()));
    } catch (_) {
      emit(const OffersState(status: LoadStatus.failure));
    }
  }
}
