defmodule Inventario do
  # Utiles
  defp parse_int(s) when is_binary(s) do
    s = String.trim(s)
    case Integer.parse(s) do
      {n, rest} when rest == "" -> {:ok, n}
      _ -> {:error, :entero_invalido}
    end
  end

  defp valid_tipo?("ENTRADA"), do: true
  defp valid_tipo?("SALIDA"), do: true
  defp valid_tipo?(_), do: false

  defp parse_fecha(fecha) when is_binary(fecha) do
    parts = String.split(String.trim(fecha), "-")
    case parts do
      [y, m, d] ->
        with {:ok, yy} <- parse_int(y),
             {:ok, mm} <- parse_int(m),
             {:ok, dd} <- parse_int(d),
             true <- yy > 0 and mm >= 1 and mm <= 12 and dd >= 1 and dd <= 31 do
          {:ok, {yy, mm, dd}}
        else
          false -> {:error, :fecha_fuera_de_rango}
          {:error, _} -> {:error, :fecha_invalida}
        end
      _ -> {:error, :formato_fecha}
    end
  end

  defp fecha_key({y, m, d}), do: y * 10_000 + m * 100 + d

  # Lector de piezas.csv
  def leer_piezas(path) do
    case File.read(path) do
      {:ok, content} ->
        lineas = String.split(content, "\n")
        parse_piezas(lineas, [])
      {:error, razon} -> {:error, {:file_error, razon}}
    end
  end

  defp parse_piezas([], acc), do: {:ok, reverse(acc, [])}
  defp parse_piezas([line | rest], acc) do
    line = String.trim(line)
    case line do
      "" -> parse_piezas(rest, acc)
      _ ->
        case parse_pieza_line(line) do
          {:ok, pieza} -> parse_piezas(rest, [pieza | acc])
          {:error, e} -> {:error, {:linea_invalida, e, line}}
        end
    end
  end

  defp parse_pieza_line(line) do
    parts = String.split(line, ",")
    case parts do
      [codigo, nombre, valor, unidad, stock] ->
        with {:ok, v} <- parse_int(valor),
             {:ok, s} <- parse_int(stock) do
          {:ok, %Pieza{codigo: String.trim(codigo), nombre: String.trim(nombre), valor: v, unidad: String.trim(unidad), stock: s}}
        else
          {:error, e} -> {:error, e}
        end
      _ -> {:error, :campos_pieza}
    end
  end

  # Recursivo: contar piezas con stock < t
  def contar_stock_menor(_, t) when not is_integer(t), do: {:error, :umbral_invalido}
  def contar_stock_menor(piezas, t), do: {:ok, contar_menor_rec(piezas, t, 0)}
  defp contar_menor_rec([], _t, acc), do: acc
  defp contar_menor_rec([%Pieza{stock: s} | rest], t, acc) do
    if s < t, do: contar_menor_rec(rest, t, acc + 1), else: contar_menor_rec(rest, t, acc)
  end

  # Lector de movimientos.csv
  def leer_movimientos(path) do
    case File.read(path) do
      {:ok, content} ->
        lineas = String.split(content, "\n")
        parse_movs(lineas, [])
      {:error, razon} -> {:error, {:file_error, razon}}
    end
  end

  defp parse_movs([], acc), do: {:ok, reverse(acc, [])}
  defp parse_movs([line | rest], acc) do
    line = String.trim(line)
    case line do
      "" -> parse_movs(rest, acc)
      _ ->
        case parse_mov_line(line) do
          {:ok, mov} -> parse_movs(rest, [mov | acc])
          {:error, e} -> {:error, {:linea_invalida, e, line}}
        end
    end
  end

  defp parse_mov_line(line) do
    parts = String.split(line, ",")
    case parts do
      [codigo, tipo, cantidad, fecha] ->
        codigo = String.trim(codigo)
        tipo = String.trim(tipo)
        with true <- valid_tipo?(tipo) or {:error, :tipo},
             {:ok, cant} <- parse_int(cantidad),
             true <- cant > 0 or {:error, :cantidad_no_positiva},
             {:ok, _} <- parse_fecha(fecha) do
          {:ok, %Movimiento{codigo: codigo, tipo: tipo, cantidad: cant, fecha: String.trim(fecha)}}
        else
          {:error, e} -> {:error, e}
          false -> {:error, :tipo}
        end
      _ -> {:error, :campos_mov}
    end
  end

  # Aplicar movimientos a lista de piezas
  def aplicar_movimientos(piezas, movimientos) do
    aplicar_movs_rec(piezas, movimientos)
  end

  defp aplicar_movs_rec(piezas, []), do: {:ok, piezas}
  defp aplicar_movs_rec(piezas, [%Movimiento{} = m | rest]) do
    delta = if m.tipo == "ENTRADA", do: m.cantidad, else: -m.cantidad
    case actualizar_stock_por_codigo(piezas, m.codigo, delta, []) do
      {:ok, nuevas} -> aplicar_movs_rec(nuevas, rest)
      {:error, e} -> {:error, e}
    end
  end

  defp actualizar_stock_por_codigo([], codigo, _delta, _acc), do: {:error, {:pieza_no_encontrada, codigo}}
  defp actualizar_stock_por_codigo([%Pieza{codigo: c} = p | rest], codigo, delta, acc) do
    if c == codigo do
      nuevo = %Pieza{p | stock: p.stock + delta}
      {:ok, reverse(acc, [nuevo | rest])}
    else
      actualizar_stock_por_codigo(rest, codigo, delta, [p | acc])
    end
  end

  # Persistir inventario_actual.csv
  def escribir_inventario(path, piezas) do
    contenido = piezas_a_csv(piezas, [])
    File.write(path, contenido)
  end

  defp piezas_a_csv([], acc), do: to_string(reverse_chars(acc, []))
  defp piezas_a_csv([%Pieza{} = p | rest], acc) do
    linea = p.codigo <> "," <> p.nombre <> "," <> Integer.to_string(p.valor) <> "," <> p.unidad <> "," <> Integer.to_string(p.stock) <> "\n"
    piezas_a_csv(rest, [linea | acc])
  end

  # Sumar unidades movidas en rango [fini, ffin]
  def total_movido_en_rango(movs, fini, ffin) do
    with {:ok, fi} <- parse_fecha(fini),
         {:ok, ff} <- parse_fecha(ffin) do
      fk_i = fecha_key(fi)
      fk_f = fecha_key(ff)
      {:ok, sumar_en_rango_rec(movs, fk_i, fk_f, 0)}
    else
      {:error, e} -> {:error, e}
    end
  end

  defp sumar_en_rango_rec([], _fi, _ff, acc), do: acc
  defp sumar_en_rango_rec([%Movimiento{fecha: f, cantidad: c} | rest], fi, ff, acc) do
    case parse_fecha(f) do
      {:ok, ftupla} ->
        fk = fecha_key(ftupla)
        if fk >= fi and fk <= ff do
          sumar_en_rango_rec(rest, fi, ff, acc + c)
        else
          sumar_en_rango_rec(rest, fi, ff, acc)
        end
      _ -> sumar_en_rango_rec(rest, fi, ff, acc)
    end
  end

  # Eliminar duplicados por codigo, preservando la primera aparicion
  def dedup_por_codigo(piezas) do
    {:ok, reverse(dedup_rec(piezas, [], []), [])}
  end

  defp dedup_rec([], _vistos, acc), do: acc
  defp dedup_rec([%Pieza{codigo: c} = p | rest], vistos, acc) do
    if contiene?(vistos, c) do
      dedup_rec(rest, vistos, acc)
    else
      dedup_rec(rest, [c | vistos], [p | acc])
    end
  end

  defp contiene?([], _), do: false
  defp contiene?([x | xs], y) do
    if x == y, do: true, else: contiene?(xs, y)
  end

  # Utilidades recursivas para listas sin Enum
  defp reverse(list, acc) do
    case list do
      [] -> acc
      [h | t] -> reverse(t, [h | acc])
    end
  end

  defp reverse_chars(list, acc) do
    case list do
      [] -> acc
      [h | t] -> reverse_chars(t, [h | acc])
    end
  end

  # Crear y agregar pieza manualmente
  def crear_pieza(codigo, nombre, valor_str, unidad, stock_str) do
    codigo = String.trim(codigo || "")
    nombre = String.trim(nombre || "")
    unidad = String.trim(unidad || "")
    with true <- codigo != "" or {:error, :codigo_vacio},
         true <- nombre != "" or {:error, :nombre_vacio},
         true <- unidad != "" or {:error, :unidad_vacia},
         {:ok, valor} <- parse_int(to_string(valor_str || "")),
         {:ok, stock} <- parse_int(to_string(stock_str || "")) do
      {:ok, %Pieza{codigo: codigo, nombre: nombre, valor: valor, unidad: unidad, stock: stock}}
    else
      {:error, e} -> {:error, e}
      false -> {:error, :datos_invalidos}
    end
  end

  def agregar_pieza(nil, %Pieza{} = p), do: {:ok, [p]}
  def agregar_pieza(lista, %Pieza{} = p) do
    if existe_codigo?(lista, p.codigo) do
      {:error, {:codigo_duplicado, p.codigo}}
    else
      {:ok, [p | lista]}
    end
  end

  defp existe_codigo?([], _), do: false
  defp existe_codigo?([%Pieza{codigo: c} | rest], codigo) do
    if c == codigo, do: true, else: existe_codigo?(rest, codigo)
  end
end
