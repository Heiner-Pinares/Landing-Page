from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [('Landing_principal', '0002_announcement_created_at')]

    operations = [
        migrations.CreateModel(
            name='PublicationSection',
            fields=[
                ('id', models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name='ID')),
                ('name', models.CharField(max_length=80, unique=True)),
                ('order', models.PositiveIntegerField(default=0)),
            ],
            options={'ordering': ['order', 'name']},
        ),
        migrations.CreateModel(
            name='Publication',
            fields=[
                ('id', models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name='ID')),
                ('title', models.CharField(max_length=160)),
                ('image', models.ImageField(upload_to='publications/%Y/%m/')),
                ('year', models.PositiveSmallIntegerField()),
                ('month', models.PositiveSmallIntegerField()),
                ('created_at', models.DateTimeField(auto_now_add=True)),
                ('section', models.ForeignKey(on_delete=django.db.models.deletion.PROTECT, related_name='publications', to='Landing_principal.publicationsection')),
            ],
            options={'ordering': ['-year', '-month', '-created_at', '-id']},
        ),
        migrations.AddIndex(
            model_name='publication',
            index=models.Index(fields=['section', '-year', '-month'], name='Landing_pr_section_37dd70_idx'),
        ),
    ]
