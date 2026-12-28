from datetime import date
from pathlib import Path

from django import forms
from django.core.exceptions import ValidationError
from django.db.models.fields.files import FieldFile

from .models import Publication, PublicationSection


class SectionForm(forms.ModelForm):
    class Meta:
        model = PublicationSection
        fields = ['name', 'order']
        labels = {'name': 'Nombre', 'order': 'Orden'}


class PublicationForm(forms.ModelForm):
    class Meta:
        model = Publication
        fields = ['section', 'year', 'month', 'title', 'image']
        labels = {'section': 'Sección', 'year': 'Año', 'month': 'Mes', 'title': 'Título', 'image': 'Imagen'}
        widgets = {'year': forms.NumberInput(attrs={'min': 2000, 'max': 2100}), 'month': forms.NumberInput(attrs={'min': 1, 'max': 12})}

    def clean_year(self):
        year = self.cleaned_data['year']
        if not 2000 <= year <= date.today().year + 5:
            raise ValidationError('El año no es válido.')
        return year

    def clean_month(self):
        month = self.cleaned_data['month']
        if not 1 <= month <= 12:
            raise ValidationError('El mes debe estar entre 1 y 12.')
        return month

    def clean_image(self):
        image = self.cleaned_data.get('image')
        if not image:
            return image
        if isinstance(image, FieldFile):
            return image
        if image.size > 20 * 1024 * 1024:
            raise ValidationError('La imagen no puede superar 20 MB.')
        if Path(image.name).suffix.lower() not in {'.png', '.jpg', '.jpeg', '.webp', '.gif'}:
            raise ValidationError('Formato de imagen no permitido.')
        try:
            from PIL import Image
            image.seek(0)
            with Image.open(image) as opened:
                if opened.format not in {'PNG', 'JPEG', 'WEBP', 'GIF'}:
                    raise ValueError('Formato no permitido')
                opened.verify()
            image.seek(0)
        except (OSError, ValueError, ImportError):
            raise ValidationError('El archivo no es una imagen válida.')
        return image
