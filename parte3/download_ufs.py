"""Baixa os CSVs de Ensino exigidos pelo workflow do Apache Hop."""

import argparse
import csv
from pathlib import Path
from shutil import copyfileobj
from tempfile import NamedTemporaryFile
from urllib.request import urlopen
from xml.etree import ElementTree


ROOT = Path(__file__).resolve().parent
PORTAL = "https://dados.ufs.br/dataset"
DATASETS = {
    "unidade": ("unidades_academicas", ["uni-csv-unidades-academicas-da-ufs"]),
    "docente": ("docentes", ["doc-csv-docentes-da-ufs"]),
    "componente": ("componentes_curriculares", ["com-csv-componentes-curriculares-da-ufs"]),
    "turma": ("turmas", [f"tur-csv-turmas-de-{year}" for year in range(2020, 2027)]),
}


def csv_header(resource_type):
    pipeline = ROOT / "pipelines" / f"extrair-ufs-{resource_type}.hpl"
    fields = ElementTree.parse(pipeline).findall(
        "./transform[type='TextFileInput2']/fields/field/name"
    )
    return [field.text for field in fields]


def download_file(directory, dataset, resource, expected_header):
    filename = f"{resource}.csv"
    url = f"{PORTAL}/{dataset}/resource/{resource}/download/{filename}"
    temporary = None
    try:
        with NamedTemporaryFile(dir=directory, delete=False) as temp:
            temporary = Path(temp.name)
            with urlopen(url, timeout=60) as response:
                copyfileobj(response, temp)
        with temporary.open(encoding="utf-8-sig", newline="") as csv_file:
            reader = csv.reader(csv_file)
            if next(reader, None) != expected_header or next(reader, None) is None:
                raise ValueError(f"CSV vazio ou com cabeçalho incompatível: {filename}")
        temporary.replace(directory / filename)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)
    print(filename)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "data" / "ufs")
    directory = parser.parse_args().output
    directory.mkdir(parents=True, exist_ok=True)

    for resource_type, (dataset, resources) in DATASETS.items():
        expected_header = csv_header(resource_type)
        for resource in resources:
            download_file(directory, dataset, resource, expected_header)


if __name__ == "__main__":
    main()
