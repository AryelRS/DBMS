import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shad;

/// Traducción del contrato público de shadcn_flutter 0.0.53.
class DbmsLocalizations extends shad.ShadcnLocalizations {
  DbmsLocalizations() : super('es');
  static const delegate = _SpanishDelegate();
  @override
  String get formNotEmpty => 'Este campo es obligatorio';
  @override
  String get invalidValue => 'Valor no válido';
  @override
  String get invalidEmail => 'Correo no válido';
  @override
  String get invalidURL => 'URL no válida';
  @override
  String get formPhoneNumberInvalid => 'Número de teléfono no válido';
  @override
  String get formPhoneNumberEmpty => 'El teléfono es obligatorio';
  @override
  String get formPasswordDigits => 'Debe contener al menos un dígito';
  @override
  String get formPasswordLowercase =>
      'Debe contener al menos una letra minúscula';
  @override
  String get formPasswordUppercase =>
      'Debe contener al menos una letra mayúscula';
  @override
  String get formPasswordSpecial =>
      'Debe contener al menos un carácter especial';
  @override
  String get commandSearch => 'Buscar comandos…';
  @override
  String get commandEmpty => 'No se encontraron resultados.';
  @override
  String get datePickerSelectYear => 'Seleccionar año';
  @override
  String get abbreviatedMonday => 'Lu';
  @override
  String get abbreviatedTuesday => 'Ma';
  @override
  String get abbreviatedWednesday => 'Mi';
  @override
  String get abbreviatedThursday => 'Ju';
  @override
  String get abbreviatedFriday => 'Vi';
  @override
  String get abbreviatedSaturday => 'Sá';
  @override
  String get abbreviatedSunday => 'Do';
  @override
  String get monthJanuary => 'Enero';
  @override
  String get monthFebruary => 'Febrero';
  @override
  String get monthMarch => 'Marzo';
  @override
  String get monthApril => 'Abril';
  @override
  String get monthMay => 'Mayo';
  @override
  String get monthJune => 'Junio';
  @override
  String get monthJuly => 'Julio';
  @override
  String get monthAugust => 'Agosto';
  @override
  String get monthSeptember => 'Septiembre';
  @override
  String get monthOctober => 'Octubre';
  @override
  String get monthNovember => 'Noviembre';
  @override
  String get monthDecember => 'Diciembre';
  @override
  String get abbreviatedJanuary => 'Ene';
  @override
  String get abbreviatedFebruary => 'Feb';
  @override
  String get abbreviatedMarch => 'Mar';
  @override
  String get abbreviatedApril => 'Abr';
  @override
  String get abbreviatedMay => 'Mayo';
  @override
  String get abbreviatedJune => 'Jun';
  @override
  String get abbreviatedJuly => 'Jul';
  @override
  String get abbreviatedAugust => 'Ago';
  @override
  String get abbreviatedSeptember => 'Sep';
  @override
  String get abbreviatedOctober => 'Oct';
  @override
  String get abbreviatedNovember => 'Nov';
  @override
  String get abbreviatedDecember => 'Dic';
  @override
  String get buttonCancel => 'Cancelar';
  @override
  String get buttonSave => 'Guardar';
  @override
  String get timeHour => 'Hora';
  @override
  String get timeMinute => 'Minuto';
  @override
  String get timeSecond => 'Segundo';
  @override
  String get timeAM => 'AM';
  @override
  String get timePM => 'PM';
  @override
  String get colorRed => 'Rojo';
  @override
  String get colorGreen => 'Verde';
  @override
  String get colorBlue => 'Azul';
  @override
  String get colorAlpha => 'Alfa';
  @override
  String get colorHue => 'Tono';
  @override
  String get colorSaturation => 'Sat';
  @override
  String get colorValue => 'Val';
  @override
  String get colorLightness => 'Lum';
  @override
  String get menuCut => 'Cortar';
  @override
  String get menuCopy => 'Copiar';
  @override
  String get menuPaste => 'Pegar';
  @override
  String get menuSelectAll => 'Seleccionar todo';
  @override
  String get menuUndo => 'Deshacer';
  @override
  String get menuRedo => 'Rehacer';
  @override
  String get menuDelete => 'Eliminar';
  @override
  String get menuShare => 'Compartir';
  @override
  String get menuSearchWeb => 'Buscar en internet';
  @override
  String get menuLiveTextInput => 'Entrada de texto en vivo';
  @override
  String get placeholderDatePicker => 'Seleccionar fecha';
  @override
  String get placeholderTimePicker => 'Seleccionar hora';
  @override
  String get placeholderColorPicker => 'Seleccionar color';
  @override
  String get buttonPrevious => 'Anterior';
  @override
  String get buttonNext => 'Siguiente';
  @override
  String get refreshTriggerPull => 'Desliza para actualizar';
  @override
  String get refreshTriggerRelease => 'Suelta para actualizar';
  @override
  String get refreshTriggerRefreshing => 'Actualizando…';
  @override
  String get refreshTriggerComplete => 'Actualización completada';
  @override
  String get colorPickerTabRecent => 'Recientes';
  @override
  String get colorPickerTabRGB => 'RGB';
  @override
  String get colorPickerTabHSV => 'HSV';
  @override
  String get colorPickerTabHSL => 'HSL';
  @override
  String get colorPickerTabHEX => 'HEX';
  @override
  String get commandMoveUp => 'Subir';
  @override
  String get commandMoveDown => 'Bajar';
  @override
  String get commandActivate => 'Seleccionar';
  @override
  String get dataTableNext => 'Siguiente';
  @override
  String get dataTablePrevious => 'Anterior';
  @override
  String get dataTableColumns => 'Columnas';
  @override
  String get timeDaysAbbreviation => 'DD';
  @override
  String get timeHoursAbbreviation => 'HH';
  @override
  String get timeMinutesAbbreviation => 'MM';
  @override
  String get timeSecondsAbbreviation => 'SS';
  @override
  String get placeholderDurationPicker => 'Seleccionar duración';
  @override
  String get durationDay => 'Día';
  @override
  String get durationHour => 'Hora';
  @override
  String get durationMinute => 'Minuto';
  @override
  String get durationSecond => 'Segundo';
  @override
  String formLessThan(double value) => 'Debe ser menor que $value';
  @override
  String formGreaterThan(double value) => 'Debe ser mayor que $value';
  @override
  String formLessThanOrEqualTo(double value) =>
      'Debe ser menor o igual a $value';
  @override
  String formGreaterThanOrEqualTo(double value) =>
      'Debe ser mayor o igual a $value';
  @override
  String formBetweenInclusively(double min, double max) =>
      'Debe estar entre $min y $max (inclusive)';
  @override
  String formBetweenExclusively(double min, double max) =>
      'Debe estar entre $min y $max (exclusive)';
  @override
  String formLengthLessThan(int value) =>
      'Debe contener al menos $value caracteres';
  @override
  String formLengthGreaterThan(int value) =>
      'Debe contener como máximo $value caracteres';
  @override
  String dataTableSelectedRows(int count, int total) =>
      '$count de $total filas seleccionadas.';
}

class _SpanishDelegate extends LocalizationsDelegate<shad.ShadcnLocalizations> {
  const _SpanishDelegate();
  @override
  bool isSupported(Locale locale) => locale.languageCode == 'es';
  @override
  Future<shad.ShadcnLocalizations> load(Locale locale) =>
      SynchronousFuture(DbmsLocalizations());
  @override
  bool shouldReload(_SpanishDelegate old) => false;
}
